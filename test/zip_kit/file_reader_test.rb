require "test_helper"
require "timeout"

class FileReaderTest < TestCase
  context "with a file without EOCD" do
    test "raises the MissingEOCD exception and refuses to read" do
      f = StringIO.new
      10.times { f << ("A" * 1_024) }
      f.rewind

      assert_raises(ZipKit::FileReader::MissingEOCD) { ZipKit::FileReader.read_zip_structure(io: f) }
    end

    test "raises MissingEOCD for an empty StringIO" do
      assert_raises(ZipKit::FileReader::MissingEOCD) { ZipKit::FileReader.read_zip_structure(io: StringIO.new) }
    end

    test "raises MissingEOCD for an empty File" do
      f = ManagedTempfile.new("empty")
      assert_raises(ZipKit::FileReader::MissingEOCD) { ZipKit::FileReader.read_zip_structure(io: f) }
    end
  end

  describe "read_zip_straight_ahead" do
    test "returns all the entries it can recover" do
      zipfile = StringIO.new
      war_and_peace = File.binread(__dir__ + "/war-and-peace.txt")
      ZipKit::Streamer.open(zipfile) do |zip|
        zip.add_stored_entry filename: "text1.txt",
          crc32: Zlib.crc32(war_and_peace),
          size: war_and_peace.bytesize
        zip << war_and_peace
        zip.add_stored_entry filename: "text2.txt",
          crc32: Zlib.crc32(war_and_peace),
          size: war_and_peace.bytesize
        zip << war_and_peace
        zip.add_stored_entry filename: "text3.txt",
          crc32: Zlib.crc32(war_and_peace),
          size: war_and_peace.bytesize
        zip << war_and_peace
      end
      zipfile.rewind

      recovered_entries = ZipKit::FileReader.read_zip_straight_ahead(io: zipfile)
      assert_equal 3, recovered_entries.length
      recovered_entries.each do |entry|
        assert_equal 0, entry.storage_mode
        assert_equal 496_006, entry.compressed_size
        assert_equal 496_006, entry.uncompressed_size
      end

      first, second, third = recovered_entries
      assert_equal 48, first.compressed_data_offset
      assert_equal 496_102, second.compressed_data_offset
      assert_equal 992_156, third.compressed_data_offset

      recovered_entries.each do |entry|
        zipfile.seek(entry.compressed_data_offset)
        assert_equal war_and_peace[0...5], zipfile.read(5)
      end
    end

    test "recovers an entry that uses Zip64 extra fields" do
      zipfile = StringIO.new
      w = ZipKit::ZipWriter.new
      w.write_local_file_header(io: zipfile,
        filename: "big.bin",
        compressed_size: 0xFFFFFFFFFF,
        uncompressed_size: 0xFFFFFFFFF,
        crc32: 0,
        gp_flags: 0,
        mtime: Time.now,
        storage_mode: 8)
      zipfile.rewind
      recovered_entries = ZipKit::FileReader.read_zip_straight_ahead(io: zipfile)
      assert_equal 1, recovered_entries.length
      entry = recovered_entries.first
      assert_equal 0xFFFFFFFFFF, entry.compressed_size
    end

    test "raises when an entry uses a data descriptor" do
      zipfile = StringIO.new
      ZipKit::Streamer.open(zipfile) do |zip|
        zip.write_deflated_file("war-and-peace.txt") do |sink|
          sink << File.read(__dir__ + "/war-and-peace.txt")
        end
      end
      zipfile.rewind

      assert_raises(ZipKit::FileReader::UnsupportedFeature) { ZipKit::FileReader.read_zip_straight_ahead(io: zipfile) }
    end
  end

  context "with a ZIP file where the size of the central directory is recorded incorrectly, and has a wrong value" do
    test "is still able to read the entries" do
      # Purposefully create a ZIP that we will damage after
      zipfile = StringIO.new
      tolstoy = File.read(__dir__ + "/war-and-peace.txt")
      tolstoy.force_encoding(Encoding::BINARY)

      # Make a one-off Writer that corrupts the size of the central directory
      # and says there is more data in it than there actually is
      evil_writer_class = Class.new(ZipKit::ZipWriter) do
        def write_end_of_central_directory(**kwargs)
          # Pretend there has to be more data
          kwargs[:central_directory_size] = kwargs[:central_directory_size] + 64
          super
        end
      end

      ZipKit::Streamer.open(zipfile, writer: evil_writer_class.new) do |zip|
        zip.write_deflated_file("text-1.txt") { |sink| sink << tolstoy }
        zip.write_deflated_file("text-2.txt") { |sink| sink << tolstoy }
      end

      # Find the start of the EOCD record (signature, then the information
      # about disk numbers and the information about the file counts
      eocd_start_marker = [0x06054b50, 0, 0, 2, 2].pack("Vvvvv")
      eocd_offset = zipfile.string.index(eocd_start_marker)
      refute_nil eocd_offset

      # Seek to the offset where the central directory size is going to be
      # (just after the string we looked for)
      zipfile.seek(eocd_offset + eocd_start_marker.bytesize)
      # and overwrite it.
      zipfile.write([118].pack("V"))
      zipfile.rewind

      entries = ZipKit::FileReader.read_zip_structure(io: zipfile)

      assert_equal 2, entries.length
    end
  end

  context "with a Zip64 EOCD record that declares a huge size" do
    class ReadRequestMonitor < SimpleDelegator
      attr_reader :largest_read_request

      def read(n_bytes = nil, *)
        @largest_read_request = [@largest_read_request.to_i, n_bytes.to_i].max
        super
      end
    end

    def zip_with_zip64_eocd_record(record_size:)
      buf = StringIO.new
      ZipKit::Streamer.open(buf) { |zip| zip.write_stored_file("a.txt") { |sink| sink << "hi" } }
      zip = buf.string.b
      eocd_at = zip.rindex([0x06054b50].pack("V"))
      zip64_eocd_record = [0x06064b50, record_size].pack("VQ<")
      zip64_eocd_locator = [0x07064b50, 0, eocd_at, 1].pack("VVQ<V")
      zip.byteslice(0, eocd_at) + zip64_eocd_record + zip64_eocd_locator + zip.byteslice(eocd_at..)
    end

    test "raises InvalidStructure without asking the IO for that many bytes" do
      io = ReadRequestMonitor.new(StringIO.new(zip_with_zip64_eocd_record(record_size: 2**60)))

      error = assert_raises(ZipKit::FileReader::ReadError) { ZipKit::FileReader.read_zip_structure(io: io) }
      assert_operator io.largest_read_request, :<, 70_000
      assert_kind_of ZipKit::FileReader::InvalidStructure, error
    end
  end

  context "with a local header offset too large to seek to" do
    def zip_with_local_header_offset(offset)
      zip = StringIO.new
      w = ZipKit::ZipWriter.new
      w.write_local_file_header(io: zip, filename: "a.txt", compressed_size: 2, uncompressed_size: 2,
        crc32: 0, gp_flags: 0, mtime: Time.now, storage_mode: 0)
      zip << "hi"
      cdir_at = zip.tell
      w.write_central_directory_file_header(io: zip, local_file_header_location: offset, gp_flags: 0,
        storage_mode: 0, filename: "a.txt", compressed_size: 2, uncompressed_size: 2, mtime: Time.now, crc32: 0)
      w.write_end_of_central_directory(io: zip, start_of_central_directory_location: cdir_at,
        central_directory_size: zip.tell - cdir_at, num_files_in_archive: 1)
      zip.rewind
      zip
    end

    test "raises a ReadError" do
      assert_raises(ZipKit::FileReader::ReadError) do
        ZipKit::FileReader.read_zip_structure(io: zip_with_local_header_offset(2**64 - 1),
          validate: ZipKit::FileReader::SanityCheck.default.ignore(:overlapping_entries))
      end
    end
  end

  context "with data stuffed between the central directory and the EOCD" do
    class LargestReadMonitor < SimpleDelegator
      attr_reader :largest_read

      def read(*)
        super.tap { |d| @largest_read = [@largest_read.to_i, d.to_s.bytesize].max }
      end
    end

    def zip_with_padding_before_eocd(padding_size)
      buf = StringIO.new
      ZipKit::Streamer.open(buf) { |zip| zip.write_stored_file("a.txt") { |sink| sink << "hi" } }
      zip = buf.string.b
      eocd_at = zip.rindex([0x06054b50].pack("V"))
      zip.byteslice(0, eocd_at) + ("x" * padding_size) + zip.byteslice(eocd_at..)
    end

    test "only reads the declared central directory size, with some allowance for errors" do
      io = LargestReadMonitor.new(StringIO.new(zip_with_padding_before_eocd(5 * 1024 * 1024)))

      entries = ZipKit::FileReader.read_zip_structure(io: io, read_local_headers: false)

      assert_equal ["a.txt"], entries.map(&:filename)
      assert_operator io.largest_read, :<, 70_000
    end

    test "raises InvalidStructure if the central directory offset is past the end of the file" do
      zip = zip_with_padding_before_eocd(0)
      eocd_at = zip.rindex([0x06054b50].pack("V"))
      zip[eocd_at + 16, 4] = [0xFFFFFFF0].pack("V")

      assert_raises(ZipKit::FileReader::InvalidStructure) do
        ZipKit::FileReader.read_zip_structure(io: StringIO.new(zip))
      end
    end
  end

  context "with an archive which does not end at its EOCD record" do
    def zip_with_files(filenames = ["a.txt", "b.txt"])
      buf = StringIO.new
      ZipKit::Streamer.open(buf) do |zip|
        filenames.each { |filename| zip.write_deflated_file(filename) { |sink| sink << "contents of #{filename}" } }
      end
      zip = buf.string.b
      zip.byteslice(0, zip.rindex("PK\x05\x06".b) + 20) + "\0\0".b # Streamer adds a comment
    end

    def assert_reads_damaged(zip, filenames: ["a.txt", "b.txt"])
      io = StringIO.new(zip)
      archive = ZipKit::FileReader.read_zip_structure(io: io)

      assert_equal filenames, archive.map(&:filename)
      assert_equal filenames.map { |f| "contents of #{f}" }, archive.map { |entry| entry.extractor_from(io).extract }
      assert_equal [:eocd_comment_size_mismatch], archive.anomalies.map(&:kind)
    end

    def with_comment_size(zip, comment_size)
      zip.byteslice(0, zip.bytesize - 2) + [comment_size].pack("v")
    end

    test "reads an archive with padding after it" do
      assert_reads_damaged zip_with_files + ("\0".b * 1024)
    end

    test "reads an archive with a multipart boundary after it" do
      assert_reads_damaged zip_with_files + "\r\n--boundary--\r\n".b
    end

    test "reads an archive with a comment size which is too large" do
      assert_reads_damaged with_comment_size(zip_with_files, 50)
    end

    test "reads an archive with a comment size which is too small" do
      assert_reads_damaged with_comment_size(zip_with_files, 3) + "a longer comment".b
    end

    test "reads an archive with one or both bytes of the comment size missing" do
      assert_reads_damaged zip_with_files.byteslice(0..-2)
      assert_reads_damaged zip_with_files.byteslice(0..-3)
    end

    test "reads an empty archive with padding after it" do
      assert_reads_damaged zip_with_files([]) + ("\0".b * 10), filenames: []
    end

    test "refuses several archives glued together" do
      first, second = zip_with_files, zip_with_files(["c.txt"])
      # The second one is intact, has something after it, or is cut short
      [second, second + "junk".b, second.byteslice(0..-2), second.byteslice(0..-10)].each do |appended|
        [:raise, :record].each do |validate|
          assert_raises(ZipKit::FileReader::InvalidStructure) do
            ZipKit::FileReader.read_zip_structure(io: StringIO.new(first + appended), validate: validate)
          end
        end
      end
    end

    test "refuses an EOCD signature in the appended data" do
      error = assert_raises(ZipKit::FileReader::InvalidStructure) do
        ZipKit::FileReader.read_zip_structure(io: StringIO.new(zip_with_files + "PK\x05\x06 and more junk after it".b))
      end
      assert_match(/glued together/, error.message)
    end

    test "reads an archive with hundreds of stored archives inside" do
      document = zip_with_files(["word/document.xml"])
      buf = StringIO.new
      filenames = (1..600).map { |n| "#{n}.docx" }
      ZipKit::Streamer.open(buf) do |zip|
        filenames.each { |filename| zip.write_stored_file(filename) { |sink| sink << document } }
      end
      zip = buf.string.b
      tail = zip.byteslice(-65_557, 65_557)
      assert_operator tail.scan("PK\x05\x06".b).length, :>, 16

      io = StringIO.new(zip + "\r\n--boundary--\r\n".b)
      archive = ZipKit::FileReader.read_zip_structure(io: io)
      assert_equal filenames, archive.map(&:filename)
      assert_equal document, archive.last.extractor_from(io).extract
      assert_equal [:eocd_comment_size_mismatch], archive.anomalies.map(&:kind)
    end

    test "refuses more signatures after the central directory than we examine" do
      zip = zip_with_files
      eocd = zip.byteslice(-22, 22)
      error = assert_raises(ZipKit::FileReader::SuspiciousArchive) do
        ZipKit::FileReader.read_zip_structure(io: StringIO.new(zip.byteslice(0..-23) + "PK\x05\x06".b * 16 + eocd + "junk".b))
      end
      assert_equal :too_many_eocd_records, error.kind
    end

    test "refuses several EOCD records which lead to a central directory" do
      zip = zip_with_files
      error = assert_raises(ZipKit::FileReader::SuspiciousArchive) do
        ZipKit::FileReader.read_zip_structure(io: StringIO.new(zip + zip.byteslice(-22, 22) + "junk".b))
      end
      assert_equal :competing_central_directories, error.kind
    end

    test "refuses the archive if asked to" do
      validate = ZipKit::FileReader::SanityCheck.default.raise_on(:eocd_comment_size_mismatch)
      error = assert_raises(ZipKit::FileReader::SuspiciousArchive) do
        ZipKit::FileReader.read_zip_structure(io: StringIO.new(zip_with_files + "junk".b), validate: validate)
      end
      assert_equal :eocd_comment_size_mismatch, error.kind
    end

    test "raises MissingEOCD if more of the EOCD record is missing" do
      [3, 10, 22, 60].each do |n_missing|
        zip = zip_with_files
        assert_raises(ZipKit::FileReader::MissingEOCD) do
          ZipKit::FileReader.read_zip_structure(io: StringIO.new(zip.byteslice(0, zip.bytesize - n_missing)))
        end
      end
    end

    test "reads a Zip64 archive only if no more than the comment size is missing" do
      zip = zip_with_files
      eocd_offset = zip.bytesize - 22
      cdir_size, cdir_offset = zip.byteslice(eocd_offset + 12, 8).unpack("VV")
      zip64 = zip.byteslice(0, eocd_offset) +
        [0x06064b50, 44, 45, 45, 0, 0, 2, 2, cdir_size, cdir_offset].pack("VQ<vvVVQ<Q<Q<Q<") +
        [0x07064b50, 0, eocd_offset, 1].pack("VVQ<V") +
        [0x06054b50, 0, 0, 0xFFFF, 0xFFFF, 0xFFFFFFFF, 0xFFFFFFFF, 0].pack("VvvvvVVv")

      assert_reads_damaged zip64 + "junk".b
      assert_reads_damaged zip64.byteslice(0..-3)
      # The Zip64 record is intact, so these still lead to the central directory
      (3..18).each do |n_missing|
        assert_raises(ZipKit::FileReader::MissingEOCD) do
          ZipKit::FileReader.read_zip_structure(io: StringIO.new(zip64.byteslice(0, zip64.bytesize - n_missing)))
        end
      end
    end

    test "does not use the EOCD record of a stored archive if the outer one is cut short" do
      buf = StringIO.new
      ZipKit::Streamer.open(buf) { |zip| zip.write_stored_file("inner.zip") { |sink| sink << zip_with_files } }
      outer = buf.string.b
      cut_short = outer.byteslice(0, outer.rindex("PK\x05\x06".b))
      assert_raises(ZipKit::FileReader::MissingEOCD) do
        ZipKit::FileReader.read_zip_structure(io: StringIO.new(cut_short))
      end
    end

    test "raises MissingEOCD if there is something in front of the archive too" do
      assert_raises(ZipKit::FileReader::MissingEOCD) do
        ZipKit::FileReader.read_zip_structure(io: StringIO.new("--boundary\r\n\r\n".b + zip_with_files + "\r\n--boundary--".b))
      end
    end
  end

  context "with an archive which says it is empty" do
    def zip_with(files)
      buf = StringIO.new
      ZipKit::Streamer.open(buf) do |zip|
        files.each { |filename, contents| zip.write_stored_file(filename) { |sink| sink << contents } }
      end
      buf.string.b
    end

    def empty_eocd(cdir_offset: 0, comment: "")
      [0x06054b50, 0, 0, 0, 0, 0, cdir_offset, comment.bytesize].pack("VvvvvVVv") + comment.b
    end

    def assert_reads_as_empty(zip, kinds)
      archive = ZipKit::FileReader.read_zip_structure(io: StringIO.new(zip))
      assert_equal [[], kinds], [archive.to_a, archive.anomalies.map(&:kind)]

      [:record, :VERY_DANGEROUSLY_IGNORE].each do |validate|
        assert_empty ZipKit::FileReader.read_zip_structure(io: StringIO.new(zip), validate: validate).to_a
      end
    end

    test "records if an EOCD record in front leads to files, but never returns those" do
      zip = zip_with("a.txt" => "hello")
      assert_reads_as_empty zip + empty_eocd, [:hidden_central_directory]
      assert_reads_as_empty zip + empty_eocd(comment: "nothing to see here"), [:hidden_central_directory]
      assert_reads_as_empty zip + empty_eocd(cdir_offset: zip.bytesize), [:hidden_central_directory]
      assert_reads_as_empty zip + ("\0".b * 30_000) + empty_eocd, [:hidden_central_directory]
      assert_reads_as_empty zip + empty_eocd + empty_eocd, [:hidden_central_directory]
    end

    test "refuses it if asked to" do
      validate = ZipKit::FileReader::SanityCheck.default.raise_on(:hidden_central_directory)
      error = assert_raises(ZipKit::FileReader::SuspiciousArchive) do
        ZipKit::FileReader.read_zip_structure(io: StringIO.new(zip_with("a.txt" => "hello") + empty_eocd), validate: validate)
      end
      assert_equal :hidden_central_directory, error.kind
    end

    test "does not return the files if only the number of entries is 0" do
      zip = zip_with("a.txt" => "hello")
      zip[zip.rindex("PK\x05\x06".b) + 8, 4] = "\0\0\0\0".b
      assert_reads_as_empty zip, [:excess_central_directory_entries]
    end

    test "does not mind any number of concealed archives which are not in the central directory" do
      document = zip_with("word/document.xml" => "hello")
      [1, 17, 600].each do |n|
        zip = zip_with((1..n).map { |i| ["#{i}.docx", document] })
        cdir_offset = zip.byteslice(zip.rindex("PK\x05\x06".b) + 16, 4).unpack1("V")
        entries = zip.byteslice(0, cdir_offset)
        assert_reads_as_empty entries + empty_eocd, []
        assert_reads_as_empty entries + empty_eocd(cdir_offset: cdir_offset), []
      end
    end

    test "permits an archive which really is empty" do
      assert_reads_as_empty zip_with({}), []
      assert_reads_as_empty empty_eocd(comment: "hello"), []
      assert_reads_as_empty empty_eocd + empty_eocd(cdir_offset: 22), []
    end

    test "permits an archive where storing another archive got rolled back" do
      buf = StringIO.new
      ZipKit::Streamer.open(buf) do |zip|
        writable = zip.write_stored_file("inner.zip")
        writable << zip_with("a.txt" => "hello")
        zip.rollback!
      end
      assert_includes buf.string.b, "a.txt"
      assert_reads_as_empty buf.string.b, []
    end
  end

  context "when looking for the EOCD record in a huge file" do
    # Zeros, with some bytes laid over them. Counts what gets requested
    class HugeIO
      attr_reader :size, :n_seeks, :n_reads, :bytes_read

      def initialize(size, overlays = {})
        @size, @overlays, @pos = size, overlays, 0
        @n_seeks = @n_reads = @bytes_read = 0
      end

      def tell
        @pos
      end

      def seek(to, _whence = IO::SEEK_SET)
        @n_seeks += 1
        @pos = to
        0
      end

      def read(n_bytes)
        n_bytes = [n_bytes, @size - @pos].min
        return if n_bytes <= 0
        @n_reads += 1
        @bytes_read += n_bytes
        raise "Asked for #{n_bytes} bytes at once" if n_bytes > 1024 * 1024

        out = "\0".b * n_bytes
        @overlays.each do |at, bytes|
          from = [at, @pos].max
          to = [at + bytes.bytesize, @pos + n_bytes].min
          out[from - @pos, to - from] = bytes.byteslice(from - at, to - from) if to > from
        end
        @pos += n_bytes
        out
      end
    end

    HUGE = 2**40

    def eocd_record(num_files: 1, cdir_size: 0, cdir_offset: 0, comment_size: 7)
      [0x06054b50, 0, 0, num_files, num_files, cdir_size, cdir_offset, comment_size].pack("VvvvvVVv")
    end

    def zip64_eocd(comment_size:)
      locator = [0x07064b50, 0, 4096, 1].pack("VVQ<V")
      locator + eocd_record(num_files: 0xFFFF, cdir_size: 0xFFFFFFFF, cdir_offset: 0xFFFFFFFF, comment_size: comment_size)
    end

    def zip64_record_claiming_the_entire_file
      [0x06064b50, HUGE - 8192].pack("VQ<")
    end

    # 1 read of the last 64 KB, and up to 16 records to check. Each takes 4 seeks and 8 reads at most, and
    # the largest of the reads is for a central directory entry (up to 196651 bytes)
    def assert_gives_up_quickly(io, error_class = ZipKit::FileReader::MissingEOCD)
      assert_raises(error_class) { ZipKit::FileReader.read_zip_structure(io: io) }
      assert_operator io.n_seeks, :<=, 1 + (16 * 4)
      assert_operator io.n_reads, :<=, 1 + (16 * 8)
      assert_operator io.bytes_read, :<=, 65_557 + (16 * (196_651 + 76))
    end

    test "only reads the end of the file once if there is no signature" do
      [{}, {0 => eocd_record}, {HUGE - 65_558 => eocd_record}].each do |overlays|
        io = HugeIO.new(HUGE, overlays)
        assert_gives_up_quickly io
        assert_equal [1, 1, 65_557], [io.n_seeks, io.n_reads, io.bytes_read]
      end
    end

    test "gives up quickly if the end of the file is nothing but signatures" do
      assert_gives_up_quickly HugeIO.new(HUGE, HUGE - 65_556 => [0x06054b50].pack("V") * 16_389)
    end

    test "gives up quickly if thousands of records lead to a central directory entry of the maximum size" do
      entry = [0x02014b50, 0, 0, 0, 0, 0, 0, 0, 1, 1, 0xFFFF, 0xFFFF, 0xFFFF, 0, 0, 0, 1000].pack("VvvvvvvVVVvvvvvVV")
      assert_gives_up_quickly HugeIO.new(HUGE, 2**31 => entry, HUGE - 60_000 => eocd_record(cdir_offset: 2**31) * 2000)
    end

    test "gives up quickly if Zip64 records claim to take up the entire file" do
      assert_gives_up_quickly HugeIO.new(HUGE, 4096 => zip64_record_claiming_the_entire_file, HUGE - 5000 => zip64_eocd(comment_size: 7) * 40)
    end

    test "does not read an entire Zip64 record if the comment size matches either" do
      io = HugeIO.new(HUGE, 4096 => zip64_record_claiming_the_entire_file, HUGE - 42 => zip64_eocd(comment_size: 0))
      begin
        ZipKit::FileReader.read_zip_structure(io: io)
      rescue ZipKit::FileReader::ReadError
        # What it raises depends on the rest of the record
      end
      assert_operator io.bytes_read, :<, 1024 * 1024
    end

    test "gives up quickly for random garbage made of ZIP signatures" do
      random = Random.new(42)
      signatures = [0x06054b50, 0x07064b50, 0x06064b50, 0x02014b50, 0x04034b50].map { |s| [s].pack("V") }
      200.times do
        tail = "".b
        tail << signatures.sample(random: random) << random.bytes(random.rand(24)) while tail.bytesize < 65_000
        io = HugeIO.new(HUGE, HUGE - tail.bytesize => tail)
        assert_gives_up_quickly io, ZipKit::FileReader::Error # The comment size can match by chance
      end
    end
  end

  context "with a deflated entry which inflates to more than its declared size" do
    test "raises instead of returning more than the declared uncompressed size" do
      bomb = "\0" * (10 * 1024 * 1024)
      compressed = Zlib::Deflate.new(Zlib::DEFAULT_COMPRESSION, -Zlib::MAX_WBITS).deflate(bomb, Zlib::FINISH)

      zipfile = StringIO.new
      ZipKit::Streamer.open(zipfile) do |zip|
        zip.add_deflated_entry(filename: "small.txt",
          compressed_size: compressed.bytesize,
          uncompressed_size: 1024,
          crc32: Zlib.crc32(bomb))
        zip << compressed
      end

      entry = ZipKit::FileReader.read_zip_structure(io: zipfile).first
      reader = entry.extractor_from(zipfile)
      extracted_bytes = 0
      error = begin
        extracted_bytes += reader.extract(16 * 1024).bytesize until reader.eof?
        nil
      rescue ZipKit::FileReader::InvalidStructure => e
        e
      end
      assert_operator extracted_bytes, :<=, 1024
      assert_kind_of ZipKit::FileReader::InvalidStructure, error
    end
  end

  context "with a deflated entry where zlib has output pending once it is out of input" do
    test "reads all of the entry and reaches the end" do
      contents = "a" * ((16 * 1024) + 1)
      zipfile = StringIO.new
      ZipKit::Streamer.open(zipfile) { |zip| zip.write_deflated_file("a.txt") { |sink| sink << contents } }
      entry = ZipKit::FileReader.read_zip_structure(io: zipfile).first

      [nil, 1, 7, 1024].each do |n_bytes|
        reader = entry.extractor_from(zipfile)
        readback = +""
        Timeout.timeout(5) { readback << reader.extract(n_bytes) until reader.eof? }
        assert_equal contents, readback
      end
    end
  end

  test "has a common superclass for its errors" do
    errors = ZipKit::FileReader.constants.map { |name| ZipKit::FileReader.const_get(name) }.select { |const| const.is_a?(Class) && const < StandardError }
    assert_operator errors.length, :>=, 7
    assert_equal [], errors.reject { |error_class| error_class <= ZipKit::FileReader::Error }
  end

  context "with an end-to-end ZIP file to read" do
    test "reads and uncompresses the file written deflated with data descriptors" do
      zipfile = StringIO.new
      tolstoy = File.read(__dir__ + "/war-and-peace.txt")
      tolstoy.force_encoding(Encoding::BINARY)

      ZipKit::Streamer.open(zipfile) do |zip|
        zip.write_deflated_file("war-and-peace.txt") do |sink|
          sink << tolstoy
        end
      end

      entries = ZipKit::FileReader.read_zip_structure(io: zipfile)
      assert_equal 1, entries.length

      entry = entries.first

      readback = +""
      reader = entry.extractor_from(zipfile)
      readback << reader.extract(10) until reader.eof?

      assert_equal tolstoy.bytesize, readback.bytesize
      assert_equal tolstoy[0..10], readback[0..10]
      assert_equal tolstoy[-10..], readback[-10..]
    end

    # Of these only some leave output pending in zlib once it has all of its input, which ones differs per zlib version
    test "extracts highly compressible entries in full" do
      sizes = [1, 16_384, 16_385, 16_500, 32_900, 65_800, 524_494] | (16_400..16_700).step(20).to_a
      zipfile = StringIO.new
      ZipKit::Streamer.open(zipfile) do |zip|
        sizes.each { |size| zip.write_deflated_file("#{size}.bin") { |sink| sink << ("\0" * size) } }
      end

      entries = ZipKit::FileReader.read_zip_structure(io: zipfile)
      [nil, 7, 16 * 1024].each do |n_bytes|
        extracted_sizes = entries.map do |entry|
          reader = entry.extractor_from(zipfile)
          extracted_bytes = 0
          while (chunk = reader.extract(n_bytes))
            extracted_bytes += chunk.bytesize
          end
          assert_predicate reader, :eof?
          extracted_bytes
        end
        assert_equal sizes, extracted_sizes
      end
    end

    test "leaves out what comes after the end of the deflated data" do
      contents = "hello " * 3000
      compressed = Zlib::Deflate.new(Zlib::DEFAULT_COMPRESSION, -Zlib::MAX_WBITS).deflate(contents, Zlib::FINISH) + "junk"
      zipfile = StringIO.new
      ZipKit::Streamer.open(zipfile) do |zip|
        zip.add_deflated_entry(filename: "a.txt", compressed_size: compressed.bytesize, uncompressed_size: contents.bytesize, crc32: Zlib.crc32(contents))
        zip << compressed
      end

      reader = ZipKit::FileReader.read_zip_structure(io: zipfile).first.extractor_from(zipfile)
      assert_equal contents, reader.extract
      assert_predicate reader, :eof?
    end

    test "returns what there is to inflate, and then raises, if the deflated data is cut short" do
      contents = Random.new(1).bytes(1024)
      compressed = Zlib::Deflate.new(Zlib::DEFAULT_COMPRESSION, -Zlib::MAX_WBITS).deflate(contents, Zlib::FINISH).byteslice(0, 512)
      zipfile = StringIO.new
      ZipKit::Streamer.open(zipfile) do |zip|
        zip.add_deflated_entry(filename: "cut.bin", compressed_size: compressed.bytesize, uncompressed_size: contents.bytesize, crc32: Zlib.crc32(contents))
        zip << compressed
      end

      reader = ZipKit::FileReader.read_zip_structure(io: zipfile).first.extractor_from(zipfile)
      extracted = reader.extract
      assert_equal 507, extracted.bytesize # The header of a stored block takes 5 bytes
      assert contents.start_with?(extracted)
      assert_raises(ZipKit::FileReader::InvalidStructure) { reader.extract }
    end

    test "performs local file header reads by default" do
      zipfile = StringIO.new
      tolstoy = File.read(__dir__ + "/war-and-peace.txt")
      tolstoy.force_encoding(Encoding::BINARY)

      ZipKit::Streamer.open(zipfile) do |zip|
        40.times do |i|
          zip.write_deflated_file(format("war-and-peace-%d.txt", i)) { |sink| sink << tolstoy }
        end
      end
      zipfile.rewind

      read_monitor = ReadMonitor.new(zipfile)
      _entries = ZipKit::FileReader.read_zip_structure(io: read_monitor, read_local_headers: true)
      assert_equal 44, read_monitor.num_reads
    end

    test "performs local file header reads when `read_local_headers` is set to true" do
      zipfile = StringIO.new
      tolstoy = File.read(__dir__ + "/war-and-peace.txt")
      tolstoy.force_encoding(Encoding::BINARY)

      ZipKit::Streamer.open(zipfile) do |zip|
        40.times do |i|
          zip.write_deflated_file(format("war-and-peace-%d.txt", i)) { |sink| sink << tolstoy }
        end
      end
      zipfile.rewind

      read_monitor = ReadMonitor.new(zipfile)
      entries = ZipKit::FileReader.read_zip_structure(io: read_monitor, read_local_headers: true)
      assert_equal 44, read_monitor.num_reads

      assert_equal 40, entries.length
      entry = entries.first
      assert_predicate entry, :known_offset?
    end

    test "performs a limited number of reads when `read_local_headers` is set to false" do
      zipfile = StringIO.new
      tolstoy = File.read(__dir__ + "/war-and-peace.txt")
      tolstoy.force_encoding(Encoding::BINARY)

      ZipKit::Streamer.open(zipfile) do |zip|
        40.times do |i|
          zip.write_deflated_file(format("war-and-peace-%d.txt", i)) { |sink| sink << tolstoy }
        end
      end
      zipfile.rewind
      read_monitor = ReadMonitor.new(zipfile)

      entries = ZipKit::FileReader.read_zip_structure(io: read_monitor, read_local_headers: false)

      assert_equal 4, read_monitor.num_reads
      assert_equal 40, entries.length
      entry = entries.first
      refute_predicate entry, :known_offset?
      error = assert_raises(ZipKit::FileReader::LocalHeaderPending) { entry.compressed_data_offset }
      assert_match(/read/, error.message)
    end

    test "reads the file written stored with data descriptors" do
      zipfile = StringIO.new
      tolstoy = File.binread(__dir__ + "/war-and-peace.txt")
      ZipKit::Streamer.open(zipfile) do |zip|
        zip.write_stored_file("war-and-peace.txt") do |sink|
          sink << tolstoy
        end
      end

      entries = ZipKit::FileReader.read_zip_structure(io: zipfile)
      assert_equal 1, entries.length

      entry = entries.first

      readback = entry.extractor_from(zipfile).extract
      assert_equal tolstoy.bytesize, readback.bytesize
      assert_equal tolstoy[0..10], readback[0..10]
    end
  end

  describe "#get_compressed_data_offset" do
    def file_reader
      @file_reader ||= ZipKit::FileReader.new
    end

    test "reads the offset for an entry having Zip64 extra fields" do
      w = ZipKit::ZipWriter.new
      out = StringIO.new
      out << Random.new.bytes(7_656_177)
      w.write_local_file_header(io: out,
        filename: "some file",
        compressed_size: 0xFFFFFFFF + 5,
        uncompressed_size: 0xFFFFFFFFF,
        crc32: 123,
        gp_flags: 4,
        mtime: Time.now,
        storage_mode: 8)

      out.rewind

      compressed_data_offset = file_reader.get_compressed_data_offset(io: out,
        local_file_header_offset: 7_656_177)
      assert_equal 7_656_245, compressed_data_offset
    end

    test "reads the offset for an entry having a long name" do
      w = ZipKit::ZipWriter.new
      out = StringIO.new
      out << Random.new.bytes(7)
      w.write_local_file_header(io: out,
        filename: "This is a file with a ridiculously long name.doc",
        compressed_size: 10,
        uncompressed_size: 15,
        crc32: 123,
        gp_flags: 4,
        mtime: Time.now,
        storage_mode: 8)

      out.rewind

      compressed_data_offset = file_reader.get_compressed_data_offset(io: out,
        local_file_header_offset: 7)
      assert_equal 94, compressed_data_offset
    end

    test "reads the offset for an entry whose name does not fit into the initial local header read" do
      w = ZipKit::ZipWriter.new
      out = StringIO.new
      out << Random.new.bytes(7)
      filename = "x" * 0xFFFF
      w.write_local_file_header(io: out,
        filename: filename,
        compressed_size: 10,
        uncompressed_size: 15,
        crc32: 123,
        gp_flags: 4,
        mtime: Time.now,
        storage_mode: 8)
      out << "0123456789"

      out.rewind

      compressed_data_offset = file_reader.get_compressed_data_offset(io: out,
        local_file_header_offset: 7)
      assert_equal 7 + 30 + 0xFFFF + 9, compressed_data_offset

      out.seek(7)
      entry = file_reader.read_local_file_header(io: out)
      assert_equal 0xFFFF, entry.filename.bytesize
      assert_equal 7 + 30 + 0xFFFF + 9, entry.compressed_data_offset
    end

    test "raises a ReadError when the local header is truncated past the initial read" do
      w = ZipKit::ZipWriter.new
      out = StringIO.new
      w.write_local_file_header(io: out,
        filename: "x" * 8000,
        compressed_size: 10,
        uncompressed_size: 15,
        crc32: 123,
        gp_flags: 4,
        mtime: Time.now,
        storage_mode: 8)
      truncated = StringIO.new(out.string.byteslice(0, 6000))

      assert_raises(ZipKit::FileReader::ReadError) do
        file_reader.read_local_file_header(io: truncated)
      end
    end
  end

  test "is able to latch to the EOCD location even if the signature for the EOCD record appears all over the ZIP" do
    # A VERY evil ZIP file which has this signature all over
    eocd_sig = [0x06054b50].pack("V")
    evil_str = "#{eocd_sig} and #{eocd_sig}"

    z = StringIO.new
    w = ZipKit::ZipWriter.new
    w.write_local_file_header(io: z,
      filename: evil_str,
      compressed_size: evil_str.bytesize,
      uncompressed_size: evil_str.bytesize,
      crc32: 0x06054b50,
      gp_flags: 0,
      mtime: Time.now,
      storage_mode: 0)
    z << evil_str
    where = z.tell
    w.write_central_directory_file_header(io: z,
      local_file_header_location: 0,
      gp_flags: 0,
      storage_mode: 0,
      filename: evil_str,
      compressed_size: evil_str.bytesize,
      uncompressed_size: evil_str.bytesize,
      mtime: Time.now,
      crc32: 0x06054b50)
    w.write_end_of_central_directory(io: z,
      start_of_central_directory_location: where,
      central_directory_size: z.tell - where,
      num_files_in_archive: 1,
      comment: evil_str)

    z.rewind
    # The signature contains control characters, which are not permitted in filenames
    entries = ZipKit::FileReader.read_zip_structure(io: z, validate: ZipKit::FileReader::SanityCheck.default.ignore(:unsafe_filename))
    assert_equal 1, entries.length
  end

  describe "extra field parsing" do
    def parse_out_extra_fields(extra_fields_str)
      ZipKit::FileReader.new.send(:parse_out_extra_fields, extra_fields_str)
    end

    def extra_field(header_id, payload)
      [header_id, payload.bytesize].pack("vv") + payload
    end

    test "parses consecutive extra field records" do
      extras = extra_field(0x5455, "timestamp") + extra_field(0x0001, "zip64")
      assert_equal({0x5455 => "timestamp", 0x0001 => "zip64"}, parse_out_extra_fields(extras))
    end

    test "returns an empty table for an extra field too short to hold a record header" do
      assert_equal({}, parse_out_extra_fields(""))
      assert_equal({}, parse_out_extra_fields("\x00\x00".b))
    end

    test "ignores a trailing remainder too short to hold a record header" do
      1.upto(3) do |n_padding_bytes|
        extras = extra_field(0x5455, "timestamp") + ("\x00".b * n_padding_bytes)
        assert_equal({0x5455 => "timestamp"}, parse_out_extra_fields(extras))
      end
    end

    test "ignores alignment padding which parses as records with header ID 0" do
      extras = ("\x00".b * 8) + extra_field(0x0001, "zip64")
      assert_equal({0x0001 => "zip64"}, parse_out_extra_fields(extras))
    end

    test "stops at a record which declares more payload than the extra field has left" do
      extras = extra_field(0x5455, "timestamp") + [0x7875, 64].pack("vv") + "too short"
      assert_equal({0x5455 => "timestamp"}, parse_out_extra_fields(extras))
    end

    test "stops at a run of 0xFF bytes, which can never be a well-formed record" do
      # A record with header ID 0xFFFF declares a payload of 65535 bytes, and the extra
      # field is length-prefixed with 2 bytes - so such a record needs 65539 bytes and
      # can never fit, wherever it sits. No need to treat 0xFFFF as padding separately.
      extras = extra_field(0x5455, "timestamp") + ("\xFF".b * 4)
      assert_equal({0x5455 => "timestamp"}, parse_out_extra_fields(extras))

      assert_equal({}, parse_out_extra_fields("\xFF".b * 4))
      assert_equal({}, parse_out_extra_fields("\xFF".b * 2))
    end

    test "reads an entry whose local file header extra field ends with alignment padding" do
      zipfile = StringIO.new
      ZipKit::ZipWriter.new.write_local_file_header(io: zipfile,
        filename: "big.bin",
        compressed_size: 0xFFFFFFFFFF,
        uncompressed_size: 0xFFFFFFFFF,
        crc32: 0,
        gp_flags: 0,
        mtime: Time.now,
        storage_mode: 8)

      # Pad the extra field with 2 zero bytes, which is too few to parse as a record
      header = zipfile.string.b
      filename_size, extra_size = header.unpack("@26vv")
      header[28, 2] = [extra_size + 2].pack("v")
      header.insert(30 + filename_size + extra_size, "\x00\x00".b)

      recovered_entries = ZipKit::FileReader.read_zip_straight_ahead(io: StringIO.new(header))
      assert_equal 1, recovered_entries.length
      entry = recovered_entries.first

      # The Zip64 extra field sits in front of the padding and still gets applied
      assert_equal 0xFFFFFFFFFF, entry.compressed_size
      assert_equal 30 + filename_size + extra_size + 2, entry.compressed_data_offset
    end

    test "reads an archive whose central directory extra field ends with alignment padding" do
      io = StringIO.new
      ZipKit::Streamer.open(io) { |zip| zip.write_deflated_file("a.txt") { |sink| sink << "hello" } }

      # Pad the extra field of the only central directory entry with 2 zero bytes,
      # growing the declared size of the central directory to match
      zip = io.string.b
      eocd_offset = zip.rindex("PK\x05\x06".b)
      cdir_size, cdir_offset = zip.unpack("@#{eocd_offset + 12}VV")
      filename_size, extra_size = zip.unpack("@#{cdir_offset + 28}vv")
      zip[cdir_offset + 30, 2] = [extra_size + 2].pack("v")
      zip[eocd_offset + 12, 4] = [cdir_size + 2].pack("V")
      zip.insert(cdir_offset + 46 + filename_size + extra_size, "\x00\x00".b)

      recovered_entries = ZipKit::FileReader.read_zip_structure(io: StringIO.new(zip))
      assert_equal ["a.txt"], recovered_entries.map(&:filename)
      assert_equal 5, recovered_entries.first.uncompressed_size
    end
  end

  test "can handle a Zip64 central directory fields that only contains the required fields (substitutes for standard fields)" do
    # In this example central directory, 2 entries contain Zip64 extra where
    # only the local header offset is set (8 bytes each)
    # This is the exceptional case where we have to poke at a private method directly
    File.open(__dir__ + "/cdir_entry_with_partial_use_of_zip64_extra_fields.bin", "rb") do |f|
      reader = ZipKit::FileReader.new
      entry = reader.send(:read_cdir_entry, f)
      assert_equal 4_312_401_349, entry.local_file_header_offset
      assert_equal "Motorhead - Ace Of Spades.srt", entry.filename
      assert_equal 69_121, entry.compressed_size
      assert_equal 69_121, entry.uncompressed_size
    end
  end
end
