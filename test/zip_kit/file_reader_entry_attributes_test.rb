require "test_helper"
require_relative "../support/evil_path_zips"

class FileReaderEntryAttributesTest < TestCase
  UNIX = 3
  MACOS = 19
  DOS = 0

  def entry(filename, mode: 0, host: UNIX, gp_flags: 0)
    ZipKit::FileReader::ZipEntry.new.tap do |e|
      e.filename = filename.b.freeze
      e.gp_flags = gp_flags
      e.made_by = host << 8 | 52
      e.external_attrs = mode << 16
    end
  end

  context "with the committed archives" do
    test "has an expectation for every archive, and an archive for every expectation" do
      on_disk = Dir.glob(File.join(EvilPathZips::DIRECTORY, "*.zip")).map { |path| File.basename(path, ".zip") }
      assert_equal (EvilPathZips::ARCHIVES.keys + EvilPathZips::SPECIAL_ENTRIES.keys).sort, on_disk.sort
    end

    EvilPathZips::ARCHIVES.each do |name, (expected_check, entries)|
      test "refuses #{name}.zip because of the #{expected_check} check" do
        zip_str = File.binread(File.join(EvilPathZips::DIRECTORY, "#{name}.zip"))
        assert_equal EvilPathZips.build(entries), zip_str, "the archive is out of date, run test/support/evil_path_zips.rb"

        error = assert_raises(ZipKit::FileReader::SuspiciousArchive) { ZipKit::FileReader.read_zip_structure(io: StringIO.new(zip_str)) }
        assert_equal expected_check, error.check
        assert_includes error.message, "`validate: {#{expected_check}: false}`"
      end
    end
  end

  context "entry types" do
    EvilPathZips::SPECIAL_ENTRIES.each do |name, (predicate, entries)|
      test "reads #{name}.zip and tells that the entry is #{predicate}" do
        zip_str = File.binread(File.join(EvilPathZips::DIRECTORY, "#{name}.zip"))
        assert_equal EvilPathZips.build(entries), zip_str, "the archive is out of date, run test/support/evil_path_zips.rb"
        special_entry = ZipKit::FileReader.read_zip_structure(io: StringIO.new(zip_str)).last
        assert_equal true, special_entry.public_send(predicate)
      end
    end

    def assert_type(predicate, entry)
      predicates = [:file?, :directory?, :symlink?, :special_file?]
      assert_equal [predicate], predicates.select { |name| entry.public_send(name) }
    end

    test "are mutually exclusive" do
      [UNIX, MACOS, DOS].each do |host|
        assert_type :symlink?, entry("f", mode: 0o120777, host: host)
        assert_type :symlink?, entry("f/", mode: 0o120777, host: host)
        assert_type :file?, entry("f", mode: 0o100644, host: host)
        assert_type :directory?, entry("d/", mode: 0o040755, host: host)
        [0o010644, 0o020666, 0o060660, 0o140755].each { |mode| assert_type :special_file?, entry("f", mode: mode, host: host) }
      end
      assert_type :file?, entry("f")
      assert_type :directory?, entry("d/")
    end

    test "leave the special bits out of the permissions" do
      e = entry("sh", mode: 0o106755)
      assert_equal 0o755, e.unix_permissions
      assert_predicate e, :special_permissions?

      e = entry("sh", mode: 0o100640)
      assert_equal 0o640, e.unix_permissions
      refute_predicate e, :special_permissions?

      assert_nil entry("sh").unix_permissions
    end

    test "only believes the mode from other hosts if it has a file type" do
      refute_predicate entry("f", mode: 0o004755, host: DOS), :special_permissions?
      assert_predicate entry("f", mode: 0o104755, host: DOS), :special_permissions?
    end

    test "do not need any attributes" do
      e = entry("f")
      e.made_by = nil
      e.external_attrs = nil
      assert_type :file?, e
      assert_nil e.unix_permissions
    end
  end

  context "with honest archives" do
    def assert_reads_without_anomalies(num_entries, io)
      archive = ZipKit::FileReader.read_zip_structure(io: io)
      assert_equal num_entries, archive.length
      assert_empty archive.anomalies
    end

    test "permits the output of Streamer" do
      out = StringIO.new
      ZipKit::Streamer.open(out) do |zip|
        zip.write_stored_file("top.txt") { |sink| sink << "a" }
        zip.write_deflated_file("dir/sub/nested.txt") { |sink| sink << "b" }
        zip.write_deflated_file("dir/script.sh", unix_permissions: 0o755) { |sink| sink << "c" }
        zip.write_stored_file("dir/\u65E5\u672C\u8A9E/r\u00E9sum\u00E9.txt") { |sink| sink << "d" }
        zip.add_empty_directory(dirname: "empty")
        zip.add_empty_directory(dirname: "dir/\u00E9mpty")
      end

      assert_reads_without_anomalies 6, out
    end

    test "permits the output of rubyzip" do
      out = Zip::OutputStream.write_buffer do |zip|
        zip.put_next_entry("dir/")
        zip.put_next_entry("dir/file.txt")
        zip.write("a")
      end
      assert_reads_without_anomalies 2, out
    end

    test "permits entries recovered from local headers" do
      out = StringIO.new
      ZipKit::Streamer.open(out) do |zip|
        zip.add_stored_entry(filename: "dir/a.txt", size: 1, crc32: Zlib.crc32("a"))
        zip << "a"
      end
      out.rewind
      archive = ZipKit::FileReader.read_zip_straight_ahead(io: out)
      assert_equal 1, archive.length
      assert_empty archive.anomalies
    end
  end
end
