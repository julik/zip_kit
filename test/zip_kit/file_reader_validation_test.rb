require "test_helper"
require "timeout"

class FileReaderValidationTest < TestCase
  Anomaly = ZipKit::FileReader::Anomaly
  SanityCheck = ZipKit::FileReader::SanityCheck
  EVIL_ZIPS = File.join(__dir__, "evil_zips")

  # Fixture => [the anomaly it has to raise for, what the message has to explain].
  # See test/support/evil_zips.rb for how each of them is put together
  CAUGHT_WHEN_READING = {
    "overlap_one_local_header_many_names" => [:overlapping_entries, /both use the local header at offset 0.+repeats the same compressed data/],
    "overlap_repeated_entry" => [:overlapping_entries, /both use the local header at offset 0/],
    "overlap_quoted_local_headers" => [:overlapping_entries, /inside of the entry "00.bin".+overlapping entries/],
    "overlap_quoted_by_extra_field" => [:overlapping_entries, /inside of the entry "0.bin".+overlapping entries/],
    "overlap_entry_inside_stored_entry" => [:overlapping_entries, /inside of the entry "outer.txt"/],
    "cdir_contains_local_header" => [:overlapping_entries, /inside of its own central directory/],
    "cdir_entry_refers_to_itself" => [:overlapping_entries, /inside of its own central directory/],
    "cdir_inside_entry_data" => [:overlapping_entries, /contains the central directory of its own archive/],
    "cdir_of_nested_archive" => [:planted_central_directory, /two central directories.+planted/],
    "size_impossible_for_deflate" => [:spoofed_size, /can inflate to at most/],
    "size_impossible_for_deflate_zip64" => [:spoofed_size, /declares 1152921504606846976 bytes.+can inflate to at most/],
    "size_stored_mismatch" => [:spoofed_size, /stored without compression/],
    "ratio_single_entry" => [:compression_bomb, /The entry "zeros.bin" expands.+ZIP bomb/],
    "ratio_many_small_entries" => [:compression_bomb, /The archive expands.+ZIP bomb/],
    "count_exceeds_limit" => [:too_many_entries, /1099511627776 entries/],
    "count_exceeds_central_directory" => [:spoofed_entry_count, /declares 60000 entries.+cannot hold that many/],
    "differential_two_eocd_records" => [:competing_central_directories, /every one of them leads to a central directory/],
    "differential_eocd_decoys" => [:too_many_eocd_records, /has 22 end of central directory records.+decoys/],
    "differential_two_central_directories" => [:planted_central_directory, /two central directories/]
  }

  # These do not get in our way, so they get read - and reported if somebody is interested.
  # Fixture => [class of the anomaly, what the message has to say, filenames which get read]
  REPORTED = {
    "count_hides_entries" => [Anomaly::ExcessCentralDirectoryEntries, /continues after the 1 entries/, ["harmless.txt"]],
    "differential_zip64_eocd" => [Anomaly::Zip64EOCDMismatch, /number of entries is 1 .+ but 2 in its Zip64/, ["harmless.txt", "evil.exe"]],
    "differential_filename" => [Anomaly::LocalHeaderMismatch, /filename is "wickedly.exe", but "harmless.txt" in the local header/, ["wickedly.exe"]],
    "differential_storage_mode" => [Anomaly::LocalHeaderMismatch, /storage mode/, ["a.txt"]],
    "differential_size" => [Anomaly::LocalHeaderMismatch, /compressed size is 3, but 5/, ["a.txt"]],
    "differential_unicode_path" => [Anomaly::UnicodePathMismatch, /evil.exe" in its Unicode path extra field/, ["harmless.txt"]],
    "nested_archive_with_eocd_reaching_the_end" => [Anomaly::MultipleEOCDRecords, /2 possible/, ["report.docx"]]
  }

  CAUGHT_WHEN_EXTRACTING = {
    "size_understated" => [ZipKit::FileReader::InvalidStructure, /more than its declared uncompressed size of 100/],
    "size_overstated" => [ZipKit::FileReader::SuspiciousArchive, /inflates to 50 bytes, but its declared uncompressed size is 1000/],
    "size_deflate_stream_truncated" => [ZipKit::FileReader::InvalidStructure, /ends prematurely/]
  }

  def open_evil_zip(name, &blk)
    File.open(File.join(EVIL_ZIPS, "#{name}.zip"), "rb", &blk)
  end

  def read_evil_zip(name, **options)
    open_evil_zip(name) { |f| ZipKit::FileReader.read_zip_structure(io: f, **options) }
  end

  def extract(entry, io)
    out = "".b
    reader = entry.extractor_from(io)
    out << reader.extract(1024).to_s until reader.eof?
    out
  end

  test "has an expectation for every fixture" do
    on_disk = Dir.glob("#{EVIL_ZIPS}/*.zip").map { |path| File.basename(path, ".zip") }
    assert_equal on_disk.sort, (CAUGHT_WHEN_READING.keys + CAUGHT_WHEN_EXTRACTING.keys + REPORTED.keys + %w[nested_archives overlap_only_visible_in_local_headers size_data_hidden_after_deflate_stream]).sort
  end

  CAUGHT_WHEN_READING.each do |name, (kind, message)|
    test "refuses #{name}" do
      error = assert_raises(ZipKit::FileReader::SuspiciousArchive) { read_evil_zip(name) }
      assert_equal kind, error.kind
      assert_match message, error.message
      assert_includes error.message, "SanityCheck.default.record(:#{kind})`"
      assert_kind_of ZipKit::FileReader::ReadError, error # callers which rescue ReadError keep working
    end
  end

  REPORTED.each do |name, (anomaly_class, message, filenames)|
    test "reads and reports #{name}" do
      archive = read_evil_zip(name)
      assert_equal filenames, archive.map(&:filename)
      assert_match message, archive.anomalies.grep(anomaly_class).map(&:message).first
    end
  end

  test "extracts and reports size_data_hidden_after_deflate_stream" do
    open_evil_zip("size_data_hidden_after_deflate_stream") do |f|
      entry = ZipKit::FileReader.read_zip_structure(io: f).first
      assert_equal "hello", extract(entry, f)

      reader = entry.extractor_from(f)
      reader.extract(1) until reader.eof?
      assert_equal [[Anomaly::ExcessCompressedData, entry]], reader.anomalies.map { |a| [a.class, a.entry] }
    end
  end

  CAUGHT_WHEN_EXTRACTING.each do |name, (error_class, message)|
    test "refuses to extract #{name}" do
      open_evil_zip(name) do |f|
        entry = ZipKit::FileReader.read_zip_structure(io: f).first
        error = Timeout.timeout(5) { assert_raises(error_class) { extract(entry, f) } }
        assert_match message, error.message
      end
    end
  end

  CAUGHT_WHEN_READING.each_key do |name|
    test "refuses #{name} without reading local headers" do
      error = assert_raises(ZipKit::FileReader::SuspiciousArchive) { read_evil_zip(name, read_local_headers: false) }
      assert_equal CAUGHT_WHEN_READING.fetch(name).first, error.kind
    end
  end

  test "refuses overlaps which are only visible in the local headers" do
    # The filename contains the other entry, unprintable bytes and all - so it has to get past the path checks first
    validate = SanityCheck.default.ignore(:unsafe_filename, :unknown_filename_encoding)
    assert_equal 2, read_evil_zip("overlap_only_visible_in_local_headers", read_local_headers: false, validate: validate).length
    error = assert_raises(ZipKit::FileReader::SuspiciousArchive) { read_evil_zip("overlap_only_visible_in_local_headers", validate: validate) }
    assert_equal :overlapping_entries, error.kind
    assert_match(/The entry "b.txt" starts at offset 60, inside of the entry "aaa/, error.message)
  end

  test "gives the offending entry with the error" do
    error = assert_raises(ZipKit::FileReader::SuspiciousArchive) { read_evil_zip("ratio_single_entry") }
    assert_equal "zeros.bin", error.entry.filename
  end

  test "stops at the first local header if there are overlaps, instead of doing a read per entry" do
    open_evil_zip("overlap_one_local_header_many_names") do |f|
      monitor = ReadMonitor.new(f)
      assert_raises(ZipKit::FileReader::SuspiciousArchive) { ZipKit::FileReader.read_zip_structure(io: monitor) }
      assert_operator monitor.num_reads, :<, 10
    end
  end

  test "truncates long filenames in the message" do
    zip = StringIO.new
    ZipKit::ZipWriter.new.write_local_file_header(io: zip, filename: "x" * 60_000, compressed_size: 1, uncompressed_size: 2,
      crc32: 0, gp_flags: 0, mtime: Time.now, storage_mode: 0)
    zip.rewind
    error = assert_raises(ZipKit::FileReader::SuspiciousArchive) { ZipKit::FileReader.read_zip_straight_ahead(io: zip) }
    assert_operator error.message.bytesize, :<, 1000
  end

  context "with archives inside of an archive" do
    test "refuses the bomb on the level it is on" do
      open_evil_zip("nested_archives") do |f|
        outer_entry = ZipKit::FileReader.read_zip_structure(io: f).first
        middle = StringIO.new(extract(outer_entry, f))
        middle_entry = ZipKit::FileReader.read_zip_structure(io: middle).first
        bomb = StringIO.new(extract(middle_entry, middle))
        error = assert_raises(ZipKit::FileReader::SuspiciousArchive) { ZipKit::FileReader.read_zip_structure(io: bomb) }
        assert_equal :compression_bomb, error.kind
      end
    end
  end

  context "without raising" do
    # These are complete and valid ZIPs, the overlap is the only thing wrong with them
    %w[overlap_quoted_local_headers overlap_quoted_by_extra_field].each do |name|
      test "reads #{name} in full" do
        open_evil_zip(name) do |f|
          entries = ZipKit::FileReader.read_zip_structure(io: f, validate: SanityCheck.default.ignore(:overlapping_entries, :compression_bomb))
          total = entries.sum do |entry|
            contents = extract(entry, f)
            assert_equal entry.crc32, Zlib.crc32(contents)
            contents.bytesize
          end
          assert_operator total, :>, f.size * 5000
        end
      end
    end

    [:record, :VERY_DANGEROUSLY_IGNORE].each do |validate|
      CAUGHT_WHEN_READING.each do |name, (kind, _message)|
        next if kind == :too_many_entries # there are no 2**40 entries to be read

        test "does not raise SuspiciousArchive for #{name} with #{validate.inspect}" do
          archive = read_evil_zip(name, validate: validate)
          assert_equal validate == :record, archive.anomalies.map(&:kind).include?(kind)
        rescue ZipKit::FileReader::SuspiciousArchive
          raise
        rescue ZipKit::FileReader::ReadError
          # There are fewer central directory entries than it says
          assert_equal "count_exceeds_central_directory", name
        end
      end

      %w[size_overstated size_understated].each do |name|
        test "extracts everything there is in #{name} with #{validate.inspect}" do
          open_evil_zip(name) do |f|
            reader = ZipKit::FileReader.read_zip_structure(io: f, validate: validate).first.extractor_from(f)
            contents = "".b
            contents << reader.extract(1024) until reader.eof?
            assert_operator contents.bytesize, :>, 0
            assert_equal validate == :record, reader.anomalies.map(&:kind).include?(:uncompressed_size_mismatch)
          end
        end
      end

      test "still raises if there is no more data to extract with #{validate.inspect}" do
        open_evil_zip("size_deflate_stream_truncated") do |f|
          entry = ZipKit::FileReader.read_zip_structure(io: f, validate: validate).first
          Timeout.timeout(5) { assert_raises(ZipKit::FileReader::InvalidStructure) { extract(entry, f) } }
        end
      end
    end

    test "still gives access to the other entries if a local header is damaged" do
      io = zip_with_damaged_local_header
      error = assert_raises(ZipKit::FileReader::SuspiciousArchive) { ZipKit::FileReader.read_zip_structure(io: io) }
      assert_equal [:unreadable_local_header, "b"], [error.kind, error.entry.filename]
      assert_kind_of ZipKit::FileReader::InvalidStructure, error.cause

      {record: [:unreadable_local_header], VERY_DANGEROUSLY_IGNORE: []}.each do |validate, kinds|
        archive = ZipKit::FileReader.read_zip_structure(io: io, validate: validate)
        assert_equal kinds, archive.anomalies.map(&:kind)
        a, b, c = archive
        assert_equal ["a", "c"], [extract(a, io), extract(c, io)]
        refute_predicate b, :known_offset?
        assert_raises(ZipKit::FileReader::LocalHeaderPending) { b.extractor_from(io) }
      end
    end

    def zip_with_damaged_local_header
      StringIO.new("".b).tap do |out|
        ZipKit::Streamer.open(out) do |zip|
          %w[a b c].each { |name| zip.write_stored_file(name) { |sink| sink << name } }
        end
        out.string[ZipKit::FileReader.read_zip_structure(io: out)[1].local_file_header_offset, 4] = "XXXX"
      end
    end

    test "records too many entries only once when reading straight ahead" do
      out = StringIO.new("".b)
      5.times { |i| ZipKit::ZipWriter.new.write_local_file_header(io: out, filename: i.to_s, compressed_size: 0, uncompressed_size: 0, crc32: 0, gp_flags: 0, mtime: Time.now, storage_mode: 0) }
      out.rewind
      archive = ZipKit::FileReader.read_zip_straight_ahead(io: out, validate: SanityCheck.record_all.record(:too_many_entries, limit: 2))
      assert_equal 5, archive.length
      assert_equal 1, archive.anomalies.count { |anomaly| anomaly.kind == :too_many_entries }
    end

    test "does not do any extra reads when ignoring everything" do
      open_evil_zip("differential_two_central_directories") do |f|
        reads = [:record, :VERY_DANGEROUSLY_IGNORE].map do |validate|
          monitor = ReadMonitor.new(f)
          ZipKit::FileReader.read_zip_structure(io: monitor, validate: validate)
          monitor.num_reads
        end
        assert_operator reads.last, :<, reads.first
      end
    end
  end

  context "when verifying the CRC32" do
    def zip_with_all_kinds_of_entries
      StringIO.new("".b).tap do |out|
        ZipKit::Streamer.open(out) do |zip|
          zip.write_stored_file("stored-with-data-descriptor") { |sink| sink << "hello" }
          zip.write_deflated_file("deflated-with-data-descriptor") { |sink| sink << ("hello" * 10_000) }
          zip.add_stored_entry(filename: "stored", size: 5, crc32: Zlib.crc32("hello"))
          zip << "hello"
          zip.write_stored_file("stored-empty") { |sink| }
          zip.write_deflated_file("deflated-empty") { |sink| }
        end
      end
    end

    test "accepts intact entries, whatever the size of the reads" do
      io = zip_with_all_kinds_of_entries
      ZipKit::FileReader.read_zip_structure(io: io).each do |entry|
        [nil, 1, 3, 100_000].each do |n_bytes|
          reader = entry.extractor_from(io)
          contents = "".b
          contents << reader.extract(n_bytes) until reader.eof?
          assert_equal entry.crc32, Zlib.crc32(contents), entry.filename
        end
      end
    end

    test "raises at the end of the entry if it does not match" do
      io = zip_with_all_kinds_of_entries
      ZipKit::FileReader.read_zip_structure(io: io).first(3).each do |entry|
        entry.crc32 ^= 1
        reader = entry.extractor_from(io)
        error = assert_raises(ZipKit::FileReader::SuspiciousArchive) { reader.extract(3) until reader.eof? }
        assert_equal :checksum_mismatch, error.kind
        assert_same entry, error.entry
      end
    end

    test "raises for an empty entry with a nonzero CRC32, even though extract never gets called" do
      io = zip_with_all_kinds_of_entries
      ZipKit::FileReader.read_zip_structure(io: io).last(2).each do |entry|
        entry.compressed_size = 0 # "deflated-empty" has a deflate stream which is empty
        entry.crc32 = 1
        assert_raises(ZipKit::FileReader::SuspiciousArchive) { entry.extractor_from(io) }
      end
    end

    test "can be turned off" do
      io = zip_with_all_kinds_of_entries
      entry = ZipKit::FileReader.read_zip_structure(io: io, validate: SanityCheck.default.record(:checksum_mismatch)).first
      entry.crc32 ^= 1
      assert_equal "hello", extract(entry, io)
    end
  end

  test "raises InvalidStructure if the deflated data is damaged" do
    io = StringIO.new("".b)
    ZipKit::Streamer.open(io) { |zip| zip.write_deflated_file("a.txt") { |sink| sink << "hello" } }
    entry = ZipKit::FileReader.read_zip_structure(io: io).first
    io.string.setbyte(entry.compressed_data_offset, 0xFF)
    error = assert_raises(ZipKit::FileReader::InvalidStructure) { extract(entry, io) }
    assert_kind_of Zlib::Error, error.cause
  end

  context "with data which inflates to a lot more than its size" do
    MEGABYTE = 1024 * 1024

    def with_dense_entry
      # Followed by something which does not compress, so that the ratio of the entire entry is not suspicious
      noise = Random.new(1).bytes(300 * 1024)
      io = StringIO.new("".b)
      ZipKit::Streamer.open(io) do |zip|
        zip.write_deflated_file("dense") do |sink|
          50.times { sink << "\0" * MEGABYTE }
          sink << noise
        end
      end
      yield ZipKit::FileReader.read_zip_structure(io: io).first, io, "\0" * 50 * MEGABYTE + noise
    end

    test "limits how much a single extract returns, without losing anything" do
      with_dense_entry do |entry, io, contents|
        [1000, 64 * 1024, MEGABYTE].each do |n_bytes|
          reader = entry.extractor_from(io)
          chunks = []
          chunks << reader.extract(n_bytes) until reader.eof?
          assert_operator chunks.map(&:bytesize).max, :<=, 21 * MEGABYTE
          assert contents == chunks.join, "should have extracted the same contents"
        end
      end
    end

    test "permits more if asked to read more, and returns everything without an argument" do
      with_dense_entry do |entry, io, contents|
        assert_operator entry.extractor_from(io).extract(30 * MEGABYTE).bytesize, :>=, 30 * MEGABYTE
        assert contents == entry.extractor_from(io).extract

        reader = entry.extractor_from(io)
        assert contents == reader.extract(MEGABYTE) + reader.extract
        assert_predicate reader, :eof?
      end
    end
  end

  test "refuses to extract encrypted entries" do
    io = StringIO.new("".b)
    ZipKit::Streamer.open(io) { |zip| zip.write_stored_file("a.txt") { |sink| sink << "hello" } }
    entry = ZipKit::FileReader.read_zip_structure(io: io).first
    entry.gp_flags |= 1
    assert_raises(ZipKit::FileReader::UnsupportedFeature) { entry.extractor_from(io) }
  end

  test "only raises its own errors for damaged archives, and always finishes" do
    random = Random.new(42)
    archives = Dir.glob("#{EVIL_ZIPS}/**/*.zip").map { |path| File.binread(path) }.select { |zip| zip.bytesize < 5000 }
    3000.times do |i|
      zip = archives.sample(random: random).dup
      random.rand(1..4).times do
        at = random.rand(zip.bytesize - 4)
        if random.rand(2).zero?
          zip.setbyte(at, random.rand(256))
        else
          zip[at, 4] = [[0, 0xFFFF, 0xFFFFFFFF, zip.bytesize].sample(random: random)].pack("V")
        end
      end

      begin
        io = StringIO.new(zip)
        Timeout.timeout(5) do
          ZipKit::FileReader.read_zip_structure(io: io, validate: [:raise, :record, :VERY_DANGEROUSLY_IGNORE][i % 3]).first(5).each { |entry| extract(entry, io) }
        end
      rescue ZipKit::FileReader::ReadError, ZipKit::FileReader::MissingEOCD, ZipKit::FileReader::UnsupportedFeature, ZipKit::FileReader::LocalHeaderPending
        next
      end
    end
  end

  context "with adjusted limits" do
    def zip_of(sizes)
      StringIO.new.tap do |out|
        ZipKit::Streamer.open(out) do |zip|
          sizes.each_with_index { |size, i| zip.write_deflated_file("#{i}.bin") { |sink| sink << ("\0" * size) } }
        end
      end
    end

    def assert_refused(check, **options)
      error = assert_raises(ZipKit::FileReader::SuspiciousArchive) { ZipKit::FileReader.read_zip_structure(**options) }
      assert_equal check, error.kind
    end

    test "applies the maximum number of entries" do
      zip = zip_of([1, 1, 1])
      assert_refused(:too_many_entries, io: zip, validate: SanityCheck.default.raise_on(:too_many_entries, limit: 2))
      assert_equal 3, ZipKit::FileReader.read_zip_structure(io: zip, validate: SanityCheck.default.raise_on(:too_many_entries, limit: 3)).length
    end

    test "applies the maximum size of the central directory before reading it" do
      # The comment makes for a single central directory entry of about 64 KB
      zip = zip_of([1]).string.b
      cdir_at = zip.index("PK\x01\x02".b)
      eocd_at = zip.rindex("PK\x05\x06".b)
      zip[cdir_at + 32, 2] = [0xFFFF].pack("v")
      zip[eocd_at + 12, 4] = [eocd_at - cdir_at + 0xFFFF].pack("V")
      zip.insert(eocd_at, "c" * 0xFFFF)
      size = eocd_at - cdir_at + 0xFFFF

      # Reading the central directory takes one more read than refusing it
      io = ReadMonitor.new(StringIO.new(zip))
      assert_refused(:oversized_central_directory, io: io, validate: SanityCheck.default.raise_on(:oversized_central_directory, limit: size - 1))
      reads_when_refused = io.num_reads
      assert_equal 1, ZipKit::FileReader.read_zip_structure(io: io, read_local_headers: false, validate: SanityCheck.default.raise_on(:oversized_central_directory, limit: size)).length
      assert_equal reads_when_refused + 1, io.num_reads - reads_when_refused
    end

    test "applies the maximum total uncompressed size" do
      zip = zip_of([600, 600])
      assert_refused(:excessive_uncompressed_size, io: zip, validate: SanityCheck.default.raise_on(:excessive_uncompressed_size, limit: 1000))
      assert_equal 2, ZipKit::FileReader.read_zip_structure(io: zip, validate: SanityCheck.default.raise_on(:excessive_uncompressed_size, limit: 1200)).length
    end

    test "applies the compression ratio above the threshold only" do
      zip = zip_of([1024 * 1024])
      assert_equal 1, ZipKit::FileReader.read_zip_structure(io: zip).length
      assert_refused(:compression_bomb, io: zip, validate: SanityCheck.default.raise_on(:compression_bomb, threshold: 1024))
      assert_equal 1, ZipKit::FileReader.read_zip_structure(io: zip,
        validate: SanityCheck.default.raise_on(:compression_bomb, threshold: 1024, max_ratio: 1032)).length
    end
  end

  context "when reading straight ahead" do
    def header_of(**options)
      StringIO.new.tap do |out|
        ZipKit::ZipWriter.new.write_local_file_header(io: out, crc32: 0, gp_flags: 0, mtime: Time.now, **options)
        out.rewind
      end
    end

    test "raises for a suspicious entry instead of returning the entries recovered so far" do
      spoofed = {filename: "a.txt", compressed_size: 5, uncompressed_size: 2**50, storage_mode: 8}
      error = assert_raises(ZipKit::FileReader::SuspiciousArchive) { ZipKit::FileReader.read_zip_straight_ahead(io: header_of(**spoofed)) }
      assert_equal :spoofed_size, error.kind
      assert_equal 1, ZipKit::FileReader.read_zip_straight_ahead(io: header_of(**spoofed), validate: :record).length
    end

    test "applies the maximum number of entries" do
      headers = StringIO.new(header_of(filename: "a", compressed_size: 0, uncompressed_size: 0, storage_mode: 0).string * 5)
      error = assert_raises(ZipKit::FileReader::SuspiciousArchive) do
        ZipKit::FileReader.read_zip_straight_ahead(io: headers, validate: SanityCheck.default.raise_on(:too_many_entries, limit: 3))
      end
      assert_equal :too_many_entries, error.kind
    end

    test "refuses a path traversal" do
      evil = header_of(filename: "../a", compressed_size: 0, uncompressed_size: 0, storage_mode: 0)
      error = assert_raises(ZipKit::FileReader::SuspiciousArchive) { ZipKit::FileReader.read_zip_straight_ahead(io: evil) }
      assert_equal :path_traversal, error.kind
    end
  end

  context "with archives stored inside of an archive" do
    def zip_with(files)
      StringIO.new("".b).tap do |out|
        ZipKit::Streamer.open(out) do |zip|
          files.each { |name, contents| zip.write_stored_file(name) { |sink| sink << contents } }
        end
      end
    end

    def word_document
      zip_with("[Content_Types].xml" => "<Types/>", "word/document.xml" => "<w:document/>").string
    end

    def assert_reads_cleanly(io, filenames, anomalies: [])
      archive = ZipKit::FileReader.read_zip_structure(io: io)
      assert_equal filenames, archive.map(&:filename)
      assert_equal anomalies, archive.anomalies.map(&:class)
    end

    test "reads an archive with stored Word documents in any position" do
      doc = word_document
      assert_reads_cleanly zip_with("a.docx" => doc), ["a.docx"]
      assert_reads_cleanly zip_with("a.docx" => doc, "b.txt" => "b", "c.docx" => doc), ["a.docx", "b.txt", "c.docx"]

      io = zip_with("a.docx" => zip_with("b.docx" => doc).string)
      assert_reads_cleanly io, ["a.docx"]
      inner = StringIO.new(extract(ZipKit::FileReader.read_zip_structure(io: io).first, io))
      assert_reads_cleanly inner, ["b.docx"]
    end

    test "reads such an archive if it misreports the size of its central directory" do
      [-90, -46, -1, 1, 64, 200].each do |error|
        zip = zip_with("a.docx" => word_document, "b.docx" => word_document).string
        eocd_at = zip.rindex("PK\x05\x06".b)
        size = zip.unpack1("@#{eocd_at + 12}V")
        zip[eocd_at + 12, 4] = [size + error].pack("V")
        assert_reads_cleanly StringIO.new(zip), ["a.docx", "b.docx"]
      end
    end

    test "reads such an archive if the size leads exactly to the second entry of the central directory" do
      zip = zip_with("a.docx" => word_document, "b.docx" => word_document).string
      eocd_at = zip.rindex("PK\x05\x06".b)
      zip[eocd_at + 12, 4] = [eocd_at - zip.rindex("PK\x01\x02".b)].pack("V")
      assert_reads_cleanly StringIO.new(zip), ["a.docx", "b.docx"]
    end

    test "reads an archive which has another one in its comment" do
      zip = zip_with("a.txt" => "a").string
      doc = word_document
      eocd_at = zip.rindex("PK\x05\x06".b)
      zip = zip.byteslice(0, eocd_at + 20) + [doc.bytesize].pack("v") + doc
      assert_reads_cleanly StringIO.new(zip), ["a.txt"], anomalies: [Anomaly::MultipleEOCDRecords]
    end
  end

  test "reports what a disabled check would have raised for" do
    open_evil_zip("overlap_entry_inside_stored_entry") do |f|
      archive = ZipKit::FileReader.read_zip_structure(io: f, validate: SanityCheck.default.record(:overlapping_entries))
      assert_equal [archive.last], archive.anomalies.grep(Anomaly::OverlappingEntries).map(&:entry)
    end
  end

  test "reports at most 100 anomalies of one kind" do
    out = StringIO.new("".b)
    writer = ZipKit::ZipWriter.new
    options = {compressed_size: 0, uncompressed_size: 0, crc32: 0, gp_flags: 0, mtime: Time.now, storage_mode: 0}
    offsets = 150.times.map { |i| out.tell.tap { writer.write_local_file_header(io: out, filename: "local-#{i}", **options) } }
    cdir_at = out.tell
    offsets.each_with_index { |at, i| writer.write_central_directory_file_header(io: out, local_file_header_location: at, filename: "central-#{i}", **options) }
    writer.write_end_of_central_directory(io: out, start_of_central_directory_location: cdir_at, central_directory_size: out.tell - cdir_at, num_files_in_archive: 150)

    archive = ZipKit::FileReader.read_zip_structure(io: out)
    assert_equal 150, archive.length
    assert_equal [Anomaly::LocalHeaderMismatch] * 100, archive.anomalies.map(&:class)
  end

  context "with harmless archives" do
    test "reads an archive with prepended data and adjusted offsets, like a self-extracting one" do
      out = StringIO.new
      out << "#!/bin/sh\nexit 0\n"
      records = ZipKit::Streamer.new(ZipKit::WriteAndTell.new(out))
      records.write_stored_file("a.txt") { |sink| sink << "hi" }
      records.close
      # The Streamer counts from its own start, so shift the offsets by the size of the preamble
      zip = out.string.b
      preamble_size = 17
      cdir_at = zip.index("PK\x01\x02".b)
      eocd_at = zip.rindex("PK\x05\x06".b)
      zip[cdir_at + 42, 4] = [preamble_size].pack("V")
      zip[eocd_at + 16, 4] = [cdir_at].pack("V")

      assert_equal ["a.txt"], ZipKit::FileReader.read_zip_structure(io: StringIO.new(zip)).map(&:filename)
    end

    test "reads and extracts empty files, such as lock files" do
      out = StringIO.new
      ZipKit::Streamer.open(out) do |zip|
        zip.add_stored_entry(filename: ".lock", size: 0, crc32: 0)
        zip.write_stored_file("dir/.keep") { |sink| }
        zip.write_deflated_file("dir/deflated.lock") { |sink| }
      end
      entries = ZipKit::FileReader.read_zip_structure(io: out)
      assert_equal [".lock", "dir/.keep", "dir/deflated.lock"], entries.map(&:filename)
      assert_equal ["", "", ""], entries.map { |e| extract(e, out) }
      assert_empty entries.anomalies
    end

    test "reads empty entries and an empty archive" do
      out = StringIO.new
      ZipKit::Streamer.open(out) do |zip|
        zip.add_empty_directory(dirname: "dir")
        zip.write_stored_file("dir/empty-stored") { |sink| }
        zip.write_deflated_file("dir/empty-deflated") { |sink| }
      end
      entries = ZipKit::FileReader.read_zip_structure(io: out)
      assert_equal ["", "", ""], entries.map { |e| extract(e, out) }

      empty = StringIO.new
      ZipKit::Streamer.open(empty) { |zip| }
      assert_empty ZipKit::FileReader.read_zip_structure(io: empty)
    end

    test "extracts an entry marked as deflated which has no data at all" do
      out = StringIO.new
      ZipKit::Streamer.open(out) { |zip| zip.add_deflated_entry(filename: "empty", compressed_size: 0, uncompressed_size: 0, crc32: 0) }
      entry = ZipKit::FileReader.read_zip_structure(io: out).first
      assert_equal "", extract(entry, out)
    end

    test "raises when stored data is cut short, instead of never reaching the end" do
      out = StringIO.new
      ZipKit::Streamer.open(out) { |zip| zip.write_stored_file("a.txt") { |sink| sink << "hello" } }
      entry = ZipKit::FileReader.read_zip_structure(io: out).first
      truncated = StringIO.new(out.string.byteslice(0, entry.compressed_data_offset + 2))
      Timeout.timeout(5) { assert_raises(ZipKit::FileReader::ReadError) { extract(entry, truncated) } }
    end
  end
end
