require "test_helper"

class FileReaderArchiveTest < TestCase
  def archive_of(*filenames)
    out = StringIO.new("".b)
    ZipKit::Streamer.open(out) do |zip|
      filenames.each { |filename| zip.write_stored_file(filename) { |sink| sink << filename } }
    end
    ZipKit::FileReader.read_zip_structure(io: out)
  end

  test "has both the entries and the anomalies" do
    archive = archive_of("Readme", "aux.txt")
    assert_equal ["Readme", "aux.txt"], archive.entries.map(&:filename)
    assert_equal [ZipKit::FileReader::Anomaly::UnportableFilename], archive.anomalies.map(&:class)
    assert_same archive.entries.last, archive.anomalies.first.entry
  end

  test "can be used like an Array of entries" do
    archive = archive_of("a", "b", "c")
    a, b, c = archive.entries

    assert_equal [a, b, c], archive.to_a
    assert_equal [a, b, c], archive.each.to_a
    assert_equal 3, archive.each.size
    assert_equal ["a", "b", "c"], archive.map(&:filename)
    assert_equal [b], archive.select { |entry| entry.filename == "b" }
    assert_equal [a, c, c, [b, c]], [archive.first, archive.last, archive[-1], archive[1, 2]]
    assert_equal [3, 3, 3], [archive.length, archive.size, archive.count]
    assert_equal [a, b, c, a], archive.to_a + [a]
    assert_equal [a, a, b, c], [a] + archive

    assert_equal [b, c], archive.last(2)

    first, *rest = archive
    assert_equal [a, [b, c]], [first, rest]
  end

  test "can be empty" do
    archive = archive_of
    assert_empty archive
    assert_empty archive.anomalies
    assert_nil archive.first
  end

  test "does not list all of the entries when inspected" do
    assert_equal "#<ZipKit::FileReader::Archive entries=2 anomalies=0>", archive_of("a", "b").inspect
  end
end
