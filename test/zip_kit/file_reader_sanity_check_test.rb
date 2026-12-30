require "test_helper"

class FileReaderSanityCheckTest < TestCase
  SanityCheck = ZipKit::FileReader::SanityCheck
  Anomaly = ZipKit::FileReader::Anomaly

  def reactions_of(sanity_check, *kinds)
    kinds.map { |kind| sanity_check.reaction_to(kind) }
  end

  test "has three stock ones, which have a symbol each" do
    kinds = [:path_traversal, :unportable_filename]
    {
      raise: [SanityCheck.default, [:raise, :record]],
      record: [SanityCheck.record_all, [:record, :record]],
      VERY_DANGEROUSLY_IGNORE: [SanityCheck.very_dangerously_ignore_all, [:ignore, :ignore]]
    }.each do |option, (sanity_check, reactions)|
      assert_same sanity_check, SanityCheck.from(option)
      assert_equal reactions, reactions_of(sanity_check, *kinds)
    end
    assert_same SanityCheck.default, SanityCheck.from(SanityCheck.default)
  end

  test "adjusts just the anomalies which get named" do
    sanity_check = SanityCheck.default.raise_on(:local_header_mismatch).record(:path_traversal, :unsafe_filename).ignore(:unportable_filename)
    assert_equal [:raise, :record, :record, :ignore], reactions_of(sanity_check, :local_header_mismatch, :path_traversal, :unsafe_filename, :unportable_filename)
    assert_equal [:raise, :record], reactions_of(sanity_check, :write_through_symlink, :symlink)

    only_traversal = SanityCheck.very_dangerously_ignore_all.raise_on(:path_traversal)
    assert_equal [:raise, :ignore], reactions_of(only_traversal, :path_traversal, :too_many_entries)
  end

  test "never changes" do
    SanityCheck.default.ignore(:path_traversal).raise_on(:too_many_entries, limit: 1)
    assert_equal :raise, SanityCheck.default.reaction_to(:path_traversal)
    assert_equal({limit: 500_000}, SanityCheck.default.settings_for(:too_many_entries))
    assert_predicate SanityCheck.default, :frozen?
  end

  test "adjusts the settings and keeps the ones which do not get named" do
    sanity_check = SanityCheck.default.raise_on(:compression_bomb, max_ratio: 50)
    assert_equal({max_ratio: 50, threshold: 100 * 1024 * 1024}, sanity_check.settings_for(:compression_bomb))
    sanity_check = sanity_check.record(:compression_bomb, threshold: nil)
    assert_equal({max_ratio: 50, threshold: nil}, sanity_check.settings_for(:compression_bomb))
    assert_equal :record, sanity_check.reaction_to(:compression_bomb)
  end

  test "refuses what it does not know" do
    check = SanityCheck.default
    [
      -> { check.ignore(:path_traversals) },
      -> { check.ignore },
      -> { check.raise_on(:unsafe_symlink) }, # SymlinkResolver always raises
      -> { check.raise_on(:too_many_entries, max: 5) },
      -> { check.raise_on(:path_traversal, limit: 5) },
      -> { check.raise_on(:too_many_entries, :path_traversal, limit: 5) },
      -> { check.raise_on(:too_many_entries, limit: -1) },
      -> { check.raise_on(:too_many_entries, limit: true) }
    ].each { |blk| assert_raises(ArgumentError, &blk) }
    assert_match(/available are .+:path_traversal/, assert_raises(ArgumentError) { check.ignore(:nope) }.message)

    [true, false, nil, :ignore, {too_many_entries: 5}].each do |option|
      assert_raises(ArgumentError, option.inspect) { ZipKit::FileReader.read_zip_structure(io: StringIO.new, validate: option) }
    end
  end

  test "can make a harmless anomaly raise" do
    out = StringIO.new("".b)
    ZipKit::Streamer.open(out) { |zip| ["Readme", "aux.txt"].each { |name| zip.write_stored_file(name) { |sink| } } }
    assert_equal 2, ZipKit::FileReader.read_zip_structure(io: out).length
    error = assert_raises(ZipKit::FileReader::SuspiciousArchive) do
      ZipKit::FileReader.read_zip_structure(io: out, validate: SanityCheck.default.raise_on(:unportable_filename))
    end
    assert_equal :unportable_filename, error.kind
  end

  test "can accept backslashes without accepting anything worse" do
    zip_of = ->(filename) do
      out = StringIO.new("".b)
      writer = ZipKit::ZipWriter.new
      attributes = {filename: filename, compressed_size: 0, uncompressed_size: 0, crc32: 0, gp_flags: 0, mtime: Time.at(0), storage_mode: 0}
      writer.write_local_file_header(io: out, **attributes)
      cdir_at = out.tell
      writer.write_central_directory_file_header(io: out, local_file_header_location: 0, **attributes)
      writer.write_end_of_central_directory(io: out, start_of_central_directory_location: cdir_at, central_directory_size: out.tell - cdir_at, num_files_in_archive: 1)
      out
    end
    sanity_check = SanityCheck.default.record(:backslash_in_filename)

    archive = ZipKit::FileReader.read_zip_structure(io: zip_of.call("img\\a.jpg"), validate: sanity_check)
    assert_equal [:backslash_in_filename], archive.anomalies.map(&:kind)
    {"img\\a\0.jpg" => :unsafe_filename, "..\\a.jpg" => :path_traversal, "C:\\a.jpg" => :path_traversal}.each do |filename, kind|
      error = assert_raises(ZipKit::FileReader::SuspiciousArchive) { ZipKit::FileReader.read_zip_structure(io: zip_of.call(filename), validate: sanity_check) }
      assert_equal kind, error.kind
    end
  end

  test "can refuse symlinks, which only get recorded by default" do
    File.open(File.expand_path("evil_zips/paths/symlink.zip", __dir__), "rb") do |f|
      archive = ZipKit::FileReader.read_zip_structure(io: f)
      assert_equal [[:symlink, "link"]], archive.anomalies.map { |anomaly| [anomaly.kind, anomaly.entry.filename] }

      error = assert_raises(ZipKit::FileReader::SuspiciousArchive) do
        ZipKit::FileReader.read_zip_structure(io: f, validate: SanityCheck.default.raise_on(:symlink))
      end
      assert_equal [:symlink, "link"], [error.kind, error.entry.filename]
    end
  end

  test "can refuse entries we can't extract before reading any local headers" do
    out = StringIO.new("".b)
    writer = ZipKit::ZipWriter.new
    writer.write_central_directory_file_header(io: out, local_file_header_location: 0, filename: "a.txt", compressed_size: 0,
      uncompressed_size: 0, crc32: 0, gp_flags: 1, mtime: Time.at(0), storage_mode: 0)
    out.string.prepend("\0" * 30)
    writer.write_end_of_central_directory(io: out.tap { |io| io.seek(0, IO::SEEK_END) }, start_of_central_directory_location: 30,
      central_directory_size: out.size - 30, num_files_in_archive: 1)

    archive = ZipKit::FileReader.read_zip_structure(io: out, read_local_headers: false)
    assert_equal [:unsupported_entry], archive.anomalies.map(&:kind)
    error = assert_raises(ZipKit::FileReader::SuspiciousArchive) do
      ZipKit::FileReader.read_zip_structure(io: out, read_local_headers: false, validate: SanityCheck.default.raise_on(:unsupported_entry))
    end
    assert_equal :unsupported_entry, error.kind
  end

  test "has a documented name for every anomaly" do
    documentation = File.read(File.expand_path("../../lib/zip_kit/file_reader/sanity_check.rb", __dir__))
    (Anomaly.constants.map { |name| Anomaly.const_get(name) }.grep(Class) - [Anomaly::UnsafeSymlink]).each do |anomaly_class|
      assert_includes documentation, "`:#{anomaly_class.kind}`"
    end
    assert_equal :zip64_eocd_mismatch, Anomaly::Zip64EOCDMismatch.kind
    assert_equal :multiple_eocd_records, Anomaly::MultipleEOCDRecords.kind
  end

  test "describes itself" do
    assert_equal "#<ZipKit::FileReader::SanityCheck :raise, too_many_entries: raise limit=5, unportable_filename: ignore>",
      SanityCheck.default.raise_on(:too_many_entries, limit: 5).ignore(:unportable_filename).inspect
  end
end
