require "test_helper"

# Ractor#join and Ractor#value only exist from Ruby 4.0 onwards, and older Ractor
# implementations are too different to bother with.
class RactorTest < TestCase
  def setup
    super
    skip "Ractor#value is not available on this Ruby" unless defined?(Ractor) && Ractor.method_defined?(:value)
    @experimental_warnings = Warning[:experimental]
    Warning[:experimental] = false
  end

  def teardown
    Warning[:experimental] = @experimental_warnings unless @experimental_warnings.nil?
    super
  end

  def war_and_peace_path
    @war_and_peace_path ||= File.expand_path("war-and-peace.txt", __dir__)
  end

  test "writes ZIPs in multiple Ractors" do
    ractors = 4.times.map do |n|
      Ractor.new(n, war_and_peace_path) do |n, text_path|
        out = +""
        ZipKit::Streamer.open(out, auto_rename_duplicate_filenames: true) do |zip|
          zip.write_file("heuristic-#{n}.txt") { |w| w << "hello from Ractor #{n}\n" * 10_000 }
          zip.write_file("heuristic-random-#{n}.bin") { |w| w << Random.bytes(256 * 1024) }
          zip.write_deflated_file("deflated-#{n}.txt") { |w| File.open(text_path, "rb") { |f| IO.copy_stream(f, w) } }
          zip.write_stored_file("stored-#{n}.bin") { |w| w << ("x" * 1024) }
          zip.write_stored_file("stored-#{n}.bin") { |w| w << ("y" * 1024) }
          zip.write_stored_file("caf\u00E9.txt") { |w| w << "z" }
          zip.write_stored_file("CAFE\u0301.txt") { |w| w << "z" }
          zip.add_empty_directory(dirname: "dir-#{n}")

          begin
            zip.write_file("rolled-back-#{n}.txt") { |w| raise "Discard this entry" }
          rescue RuntimeError
          end

          crc = ZipKit::StreamCRC32.from_io(StringIO.new("abc" * 1000))
          compressed = ZipKit::BlockDeflate.deflate_chunk("abc" * 1000) + ZipKit::BlockDeflate::END_MARKER
          zip.add_deflated_entry(filename: "manual-#{n}.txt", compressed_size: compressed.bytesize, uncompressed_size: 3000, crc32: crc)
          zip << compressed
        end
        out
      end
    end

    zips = ractors.map(&:value)
    assert_equal 4, zips.length

    zips.each_with_index do |bytes, n|
      entries = ZipKit::FileReader.read_zip_structure(io: StringIO.new(bytes))
      assert_equal [
        "heuristic-#{n}.txt",
        "heuristic-random-#{n}.bin",
        "deflated-#{n}.txt",
        "stored-#{n}.bin",
        "stored-#{n} (1).bin",
        "caf\u00E9.txt",
        "CAFE\u0301 (1).txt",
        "dir-#{n}/",
        "manual-#{n}.txt"
      ], entries.map { |e| e.filename.dup.force_encoding(Encoding::UTF_8) }
      extracted = entries.find { |e| e.filename == "deflated-#{n}.txt" }.extractor_from(StringIO.new(bytes)).extract
      assert_equal File.binread(war_and_peace_path), extracted
      extracted = entries.find { |e| e.filename == "manual-#{n}.txt" }.extractor_from(StringIO.new(bytes)).extract
      assert_equal "abc" * 1000, extracted
    end
  end

  test "uses OutputEnumerator, RackChunkedBody, BlockWrite and SizeEstimator in multiple Ractors" do
    ractors = 3.times.map do |n|
      Ractor.new(n) do |n|
        payload = "Payload #{n}" * 512
        predicted_size = ZipKit::SizeEstimator.estimate do |estimator|
          estimator.add_stored_entry(filename: "file-#{n}.txt", size: payload.bytesize, use_data_descriptor: true)
        end

        chunks = []
        body = ZipKit::OutputEnumerator.new(write_buffer_size: 128) do |zip|
          zip.write_stored_file("file-#{n}.txt") { |w| w << payload }
        end
        body.each { |chunk| chunks << chunk }

        chunked = []
        ZipKit::RackChunkedBody.new(chunks).each { |chunk| chunked << chunk }

        blocks = []
        writer = ZipKit::BlockWrite.new { |bytes| blocks << bytes }
        ZipKit::Streamer.open(writer) do |zip|
          zip.write_stored_file("file-#{n}.txt") { |w| w << payload }
        end
        seek_error = begin
          writer.seek(0)
        rescue => e
          e.message
        end

        [predicted_size, chunks.join, chunked.join, blocks.join, seek_error]
      end
    end

    ractors.each_with_index do |ractor, n|
      predicted_size, enumerated, chunked, block_written, seek_error = ractor.value
      assert_equal predicted_size, enumerated.bytesize
      assert chunked.end_with?("0\r\n\r\n")
      assert_match(/non-rewindable/, seek_error)
      assert_equal predicted_size, block_written.bytesize
      entries = ZipKit::FileReader.read_zip_structure(io: StringIO.new(enumerated))
      assert_equal ["file-#{n}.txt"], entries.map(&:filename)
    end
  end

  test "reads ZIPs in multiple Ractors" do
    zip_paths = 4.times.map do |n|
      tf = ManagedTempfile.new("ractor-read")
      tf.binmode
      # No data descriptors, so that read_zip_straight_ahead can read these too
      deflated = "Deflated in ZIP #{n}\n" * 1000
      stored = "Stored in ZIP #{n}\n" * 100
      compressed = ZipKit::BlockDeflate.deflate_chunk(deflated) + ZipKit::BlockDeflate::END_MARKER
      ZipKit::Streamer.open(tf) do |zip|
        zip.add_deflated_entry(filename: "deflated.txt", compressed_size: compressed.bytesize, uncompressed_size: deflated.bytesize, crc32: Zlib.crc32(deflated))
        zip << compressed
        zip.add_stored_entry(filename: "stored.txt", size: stored.bytesize, crc32: Zlib.crc32(stored))
        zip << stored
        zip.add_empty_directory(dirname: "empty")
      end
      tf.flush
      tf.path
    end

    ractors = zip_paths.map do |path|
      Ractor.new(path.dup.freeze) do |path|
        File.open(path, "rb") do |f|
          from_central_directory = ZipKit::FileReader.read_zip_structure(io: f).map do |entry|
            extracted = entry.filename.end_with?("/") ? "" : entry.extractor_from(f).extract
            [entry.filename, extracted]
          end
          f.rewind
          straight_ahead = ZipKit::FileReader.read_zip_straight_ahead(io: f).map(&:filename)
          [from_central_directory, straight_ahead]
        end
      end
    end
    ractors.each(&:join)

    ractors.each_with_index do |ractor, n|
      from_central_directory, straight_ahead = ractor.value
      assert_equal [
        ["deflated.txt", "Deflated in ZIP #{n}\n" * 1000],
        ["stored.txt", "Stored in ZIP #{n}\n" * 100],
        ["empty/", ""]
      ], from_central_directory
      assert_equal ["deflated.txt", "stored.txt", "empty/"], straight_ahead
    end
  end

  test "writes OCF containers in a Ractor" do
    ractor = Ractor.new do
      message = nil
      ZipKit::Streamer.open(StringIO.new, ocf: true) do |zip|
        zip.write_mimetype_file("application/epub+zip")
        zip.write_stored_file("caf\u00E9.xhtml") { |sink| sink << "a" }
        begin
          zip.write_stored_file("CAFE\u0301.xhtml") { |sink| sink << "b" }
        rescue ZipKit::Streamer::OCFViolation => e
          message = e.message
        end
      end
      message
    end
    assert_match(/only differs from/, ractor.value)
  end

  test "only has constants which can be used in every Ractor" do
    # `constants` leaves the private ones out, so take everything which looks like a constant in the source
    source = Dir[File.expand_path("../../lib/**/*.rb", __dir__)].map { |path| File.read(path) }.join
    names = source.scan(/\b[A-Z]\w*/).uniq
    modules = [ZipKit]
    constants = {}
    while (mod = modules.shift)
      names.select { |name| mod.const_defined?(name, false) }.each do |name|
        value = constants["#{mod}::#{name}"] = mod.const_get(name, false)
        modules << value if value.is_a?(Module) && value.name.start_with?("#{mod}::")
      end
    end

    assert_includes constants.keys, "ZipKit::FileReader::Anomaly::PathTraversal::LOOKALIKE"
    assert_equal [], constants.reject { |_name, value| Ractor.shareable?(value) }.keys
  end

  test "finds the same anomalies in a Ractor" do
    find_anomalies = <<~RUBY
      lambda do |bytes, sanity_check|
        io = StringIO.new(bytes)
        archive = ZipKit::FileReader.read_zip_structure(io: io, validate: sanity_check)
        found = archive.anomalies.map(&:message)
        archive.each do |entry|
          reader = entry.extractor_from(io)
          10.times { reader.extract(1024) unless reader.eof? }
          found.concat(reader.anomalies.map(&:message))
        rescue ZipKit::FileReader::Error => e
          found << e.message
        end
        found
      rescue ZipKit::FileReader::Error => e
        [e.message]
      end
    RUBY

    funky = StringIO.new
    ZipKit::Streamer.open(funky) do |zip|
      ["caf\u00E9.txt", "CAFE\u0301.txt", "..\uFF0Fa", "%2e%2e/b", "a//b", "a\u200Bb", "con.txt", "a\nb", "\xE9".b].each do |filename|
        zip.write_stored_file(filename) { |sink| sink << "a" }
      end
    end
    archives = Dir[File.expand_path("evil_zips/*.zip", __dir__)].sort.map { |path| File.binread(path) } + [funky.string]
    sanity_checks = [ZipKit::FileReader::SanityCheck.default, ZipKit::FileReader::SanityCheck.record_all]

    expected = sanity_checks.map { |check| archives.map { |bytes| eval(find_anomalies).call(bytes, check) } } # standard:disable Security/Eval
    ractors = sanity_checks.map do |check|
      Ractor.new(archives, check, find_anomalies) do |archives, check, code|
        archives.map { |bytes| eval(code).call(bytes, check) } # standard:disable Security/Eval
      end
    end
    assert_operator expected.last.last.length, :>=, 8
    assert_equal expected, ractors.map(&:value)
  end
end
