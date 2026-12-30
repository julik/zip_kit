require "test_helper"

# Streamer#rollback! leaves a local entry behind which is not in the central directory. That is a feature, so
# reading via the central directory must not object to it
class FileReaderRollbackTest < TestCase
  Anomaly = ZipKit::FileReader::Anomaly

  def zip
    out = StringIO.new("".b)
    ZipKit::Streamer.open(out) { |streamer| yield streamer }
    out
  end

  def add(streamer, filename, contents)
    streamer.add_stored_entry(filename: filename, size: contents.bytesize, crc32: Zlib.crc32(contents))
    streamer << contents
  end

  def add_partially(streamer, filename, contents, size:)
    streamer.add_stored_entry(filename: filename, size: size, crc32: 1)
    streamer << contents
    streamer.rollback!
  end

  def fail_midway(streamer, method_name, filename)
    streamer.public_send(method_name, filename) do |sink|
      sink << "only the beginning" * 100
      raise IOError, "the remote went away"
    end
  rescue IOError
    # The Streamer has done the rollback
  end

  def contents_of(entries, io)
    entries.map { |entry|
      reader = entry.extractor_from(io)
      contents = "".b
      contents << reader.extract(1024) until reader.eof?
      [entry.filename, contents]
    }.to_h
  end

  def assert_reads_without_anomalies(expected, io)
    [true, false].each do |read_local_headers|
      entries = ZipKit::FileReader.read_zip_structure(io: io, read_local_headers: read_local_headers, anomalies: (anomalies = []))
      assert_equal [], anomalies.map(&:message)
      assert_equal expected.keys, entries.map(&:filename)
    end
    entries = ZipKit::FileReader.read_zip_structure(io: io)
    assert_equal expected, contents_of(entries, io)
    entries.each { |entry| entry.extractor_from(io, anomalies: (anomalies = [])).extract && assert_empty(anomalies) }
  end

  test "reads an archive with several rollbacks via the central directory, without any anomalies" do
    io = zip do |streamer|
      add streamer, "a.txt", "first"
      add_partially streamer, "b.txt", "sec", size: 500
      add streamer, "b.txt", "second"
      fail_midway streamer, :write_deflated_file, "c.txt"
      fail_midway streamer, :write_stored_file, "c.txt"
      streamer.write_deflated_file("c.txt") { |sink| sink << "third" }
      add_partially streamer, "gone.txt", "", size: 10
      streamer.write_stored_file("d.txt") { |sink| sink << "fourth" }
    end
    assert_operator io.string.scan("PK\x03\x04".b).length, :>, 4 # What got rolled back is still there
    assert_reads_without_anomalies({"a.txt" => "first", "b.txt" => "second", "c.txt" => "third", "d.txt" => "fourth"}, io)
  end

  test "reads an archive which has a rollback at the very start or at the very end" do
    io = zip do |streamer|
      fail_midway streamer, :write_deflated_file, "a.txt"
      add streamer, "a.txt", "first"
      add_partially streamer, "b.txt", "sec", size: 500
    end
    assert_reads_without_anomalies({"a.txt" => "first"}, io)
  end

  test "reads an archive where everything got rolled back" do
    assert_reads_without_anomalies({}, zip { |streamer| fail_midway(streamer, :write_deflated_file, "a.txt") })
  end

  test "reads an archive where what got rolled back is complete, or an archive in itself" do
    inner = zip { |streamer| add(streamer, "inner.txt", "inner") }.string
    io = zip do |streamer|
      add streamer, "a.zip", inner
      streamer.rollback!
      add streamer, "a.zip", inner
      add_partially streamer, "b.zip", inner, size: inner.bytesize + 1
    end
    assert_reads_without_anomalies({"a.zip" => inner}, io)
  end

  context "when reading straight ahead" do
    def recover(io, **options)
      io.rewind
      entries = ZipKit::FileReader.read_zip_straight_ahead(io: io, anomalies: (anomalies = []), **options)
      [entries.map(&:filename), anomalies]
    end

    test "does not report anything without a rollback" do
      io = zip { |streamer| add(streamer, "a.txt", "first") && add(streamer, "b.txt", "second") }
      assert_equal [["a.txt", "b.txt"], []], recover(io)
      assert_equal [[], []], recover(zip { |streamer| })
    end

    test "reports that it could not get past an incomplete entry" do
      [["sec", 500], ["", 5], ["sec", 2**62]].each do |contents, size|
        io = zip do |streamer|
          add streamer, "a.txt", "first"
          add_partially streamer, "b.txt", contents, size: size
          add streamer, "b.txt", "second"
          add streamer, "c.txt", "third"
        end
        filenames, anomalies = recover(io)
        assert_equal ["a.txt", "b.txt"], filenames
        assert_equal [[Anomaly::IncompleteRecovery, "b.txt"]], anomalies.map { |a| [a.class, a.entry.filename] }
      end
    end

    test "returns both attempts if the entry was complete, and reports that they conflict" do
      io = zip do |streamer|
        add streamer, "a.txt", "first"
        streamer.rollback!
        add streamer, "a.txt", "second"
      end
      filenames, anomalies = recover(io)
      assert_equal ["a.txt", "a.txt"], filenames
      assert_equal [Anomaly::ConflictingPaths], anomalies.map(&:class)
    end

    test "reports a truncated archive" do
      io = zip { |streamer| add(streamer, "a.txt", "first") && add(streamer, "b.txt", "second") }
      cdir_at = io.string.index("PK\x01\x02".b)
      [cdir_at, cdir_at - 3].each do |size|
        filenames, anomalies = recover(StringIO.new(io.string.byteslice(0, size)))
        assert_equal ["a.txt", "b.txt"], filenames
        assert_equal [Anomaly::IncompleteRecovery], anomalies.map(&:class)
      end
    end

    test "still refuses a path traversal" do
      io = zip { |streamer| add(streamer, "../evil.txt", "boo") }
      error = assert_raises(ZipKit::FileReader::SuspiciousArchive) { recover(io) }
      assert_equal :path_traversal, error.check
    end
  end
end
