require "test_helper"
require_relative "../support/evil_path_zips"

class FileReaderEntryAttributesTest < TestCase
  CHECKS = ZipKit::FileReader.const_get(:EntryAttributeChecks) # is a private constant
  REPORT = ZipKit::FileReader.const_get(:AnomalyReport)
  UTF8 = 0x0800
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

  def check!(*entries, **options)
    validation = ZipKit::FileReader::Validation.new(**options)
    CHECKS.new(validation, REPORT.new(@anomalies = [])).check!(entries)
  end

  def assert_suspicious(check, *entries, message: nil, offender: entries.last, **options)
    error = assert_raises(ZipKit::FileReader::SuspiciousArchive) { check!(*entries, **options) }
    assert_equal check, error.check
    assert_same offender, error.entry
    assert_match(message, error.message) if message
    error
  end

  def assert_passes(*entries, **options)
    assert_nothing_raised { assert_nil check!(*entries, **options) }
  end

  def read(zip_str)
    ZipKit::FileReader.read_zip_structure(io: StringIO.new(zip_str), validate: false)
  end

  context "with the committed archives" do
    test "has an expectation for every archive, and an archive for every expectation" do
      on_disk = Dir.glob(File.join(EvilPathZips::DIRECTORY, "*.zip")).map { |path| File.basename(path, ".zip") }
      assert_equal (EvilPathZips::ARCHIVES.keys + EvilPathZips::SPECIAL_ENTRIES.keys).sort, on_disk.sort
    end

    EvilPathZips::ARCHIVES.each do |name, (expected_check, entries)|
      test "detects #{name}.zip with the #{expected_check} check" do
        zip_str = File.binread(File.join(EvilPathZips::DIRECTORY, "#{name}.zip"))
        assert_equal EvilPathZips.build(entries), zip_str, "the archive is out of date, run test/support/evil_path_zips.rb"

        error = assert_raises(ZipKit::FileReader::SuspiciousArchive) { check!(*read(zip_str)) }
        assert_equal expected_check, error.check
        assert_includes error.message, "`validate: {#{expected_check}: false}`"
      end

      test "refuses to read #{name}.zip by default because of the #{expected_check} check" do
        File.open(File.join(EvilPathZips::DIRECTORY, "#{name}.zip"), "rb") do |f|
          error = assert_raises(ZipKit::FileReader::SuspiciousArchive) { ZipKit::FileReader.read_zip_structure(io: f) }
          assert_equal expected_check, error.check
        end
      end
    end
  end

  context "path traversal" do
    {
      "/" => /absolute path/,
      "/etc/passwd" => /absolute path/,
      "\\Windows\\evil.dll" => /absolute path/,
      "//server/share/f" => /network \(UNC\) path/,
      "\\\\server\\share\\f" => /network \(UNC\) path/,
      "c:evil.dll" => /drive letter/,
      "C:\\evil.dll" => /drive letter/,
      "~/.ssh/authorized_keys" => /home directory/,
      "~root/.ssh/authorized_keys" => /home directory/,
      "../f" => /path traversal/,
      ".." => /path traversal/,
      "a/../f" => /path traversal/,
      "a/.." => /path traversal/,
      "a/../" => /path traversal/,
      "a\\..\\..\\f" => /path traversal/,
      "a/..\\f" => /path traversal/,
      ".. /f" => /trailing dots and spaces/,
      "a/.../f" => /trailing dots and spaces/,
      "%2e%2e/f" => /turns into "\.\.\/f"/,
      "a/.%2E/f" => /turns into/,
      "..%2ff" => /turns into/,
      "a%5c..%5C..%5cf" => /turns into/,
      "%252e%25252e%252ff" => /turns into/,
      "%2fetc/passwd" => /turns into "\/etc\/passwd"/,
      "\uFF0E\uFF0E\uFF0Ff" => /turns into "\.\.\/f"/,
      "a/\u2025/f" => /turns into/,
      "\u2024./f" => /turns into/,
      "\uFF0Fetc" => /turns into/,
      "a\uFF3C..\uFF3Cf" => /turns into/
    }.each do |filename, message|
      test "rejects #{filename.dump}" do
        # Whatever else is permitted, a traversal still is not
        others_off = {paths: false, filename_encoding: false, duplicate_paths: false}
        assert_suspicious :path_traversal, entry(filename), message: message
        assert_suspicious :path_traversal, entry(filename), message: message, **others_off
        assert_passes entry(filename), path_traversal: false, **others_off
      end
    end

    test "permits filenames which merely contain dots, percent signs and compatibility characters" do
      [
        "a..b", "..a/f", "a/b..", "...a", "100%.txt", "a%20b", "a%2eb", "a%2fb", "%2e", "%2e%2ea", "\u2026and more.txt",
        "\uFF21\uFF0F\uFF22.txt", "\uFF0Egit", "caf\u00E9%"
      ].each { |filename| assert_passes entry(filename) }
    end

    test "rejects entries which get written through a symlink" do
      link = entry("dir/link", mode: 0o120777)
      ["dir/link/f", "dir/link/a/b/f", "dir/link", "dir/LINK/f", "DIR/Link", "dir/link/"].each do |filename|
        through = entry(filename)
        others = [entry("dir/link!"), entry("dir/link-a/f"), entry("dir/linka"), entry("dir/a")]
        assert_suspicious :path_traversal, through, link, *others, offender: through, message: /_through_ the symbolic link "dir\/link"/
        assert_suspicious :path_traversal, link, *others, through, duplicate_paths: false
        assert_passes link, through, path_traversal: false, duplicate_paths: false
      end
      assert_suspicious :path_traversal, entry("\u00E9", mode: 0o120777), entry("e\u0301/f")
    end

    test "permits entries next to symlinks" do
      assert_passes entry("a/link", mode: 0o120777), entry("a/link2/f"), entry("a/linked"), entry("a/link.txt"), entry("link/f"), entry("b", mode: 0o120777)
    end
  end

  context "paths" do
    {
      "" => /empty filename/,
      "dir\\file.txt" => /backslash/,
      "." => /"\." path component/,
      "./" => /"\." path component/,
      "a/./f" => /"\." path component/,
      "a//f" => /empty path component/,
      "a//" => /empty path component/,
      "a\0b" => /NUL byte/,
      "a\tb" => /0x09/,
      "a\x7Fb" => /0x7F/
    }.each do |filename, message|
      test "rejects #{filename.inspect}" do
        assert_suspicious :paths, entry(filename), message: message
        assert_passes entry(filename), paths: false
      end
    end

    test "permits UTF-8 filenames without the flag, unless they are dangerous" do
      assert_passes entry("\u00E9.txt"), entry("\u65E5\u672C/\u8A9E.txt")
      ["../\u00E9", "/\u00E9", "\u00E9/../../f", "\u00E9\\f", "\u00E9\u202Efdp.exe", "\u00E9\u0085"].each do |filename|
        assert_raises(ZipKit::FileReader::SuspiciousArchive) { check!(entry(filename)) }
      end
    end

    test "rejects filenames in a legacy encoding" do
      assert_suspicious :filename_encoding, entry("r\x82sum\x82.txt"), message: /neither ASCII nor valid UTF-8/
      assert_passes entry("r\x82sum\x82.txt"), filename_encoding: false
    end

    test "rejects filenames which have the UTF-8 flag but are not UTF-8" do
      ["\xE9.txt", "..\xC0\xAFf", "\xED\xA0\x80"].each do |filename|
        assert_suspicious :filename_encoding, entry(filename, gp_flags: UTF8), message: /not valid UTF-8/
      end
    end

    test "still applies the other path checks to filenames in any encoding" do
      ["../\u00E9.txt", "../\x82.txt", "/\u00E9.txt"].each do |filename|
        assert_suspicious :path_traversal, entry(filename), filename_encoding: false
      end
      assert_suspicious :paths, entry("a\u202Eb\u00E9"), filename_encoding: false
    end

    test "rejects Unicode control characters and text direction overrides" do
      ["\u0085", "\u009B", "\u2028", "\u2029"].each do |character|
        assert_suspicious :paths, entry("a#{character}b", gp_flags: UTF8), message: /control character U\+/
      end
      ["\u202A", "\u202E", "\u2066", "\u2069"].each do |character|
        error = assert_suspicious :paths, entry("a#{character}b", gp_flags: UTF8), message: /text direction control U\+/
        refute_includes error.message, character
      end
    end

    test "permits unusual but harmless filenames" do
      [
        "a", "dir/", "dir/sub/file.txt", ".hidden", ".git/config", "..data/f", "a..b", "file.", "a b/c d", " leading",
        "~$report.docx", "~backup", "dir/~/f", "12:30.log", "aux.c", "Foo::Bar.3pm", "$HOME", "-rf", "a/b../c"
      ].each { |filename| assert_passes entry(filename) }
    end

    test "permits UTF-8 filenames which have the flag" do
      ["\u00E9.txt", "e\u0301.txt", "\u65E5\u672C\u8A9E/", "\u{1F469}\u200D\u{1F4BB}.png", "\u05D0\u200F.txt"].each do |filename|
        assert_passes entry(filename, gp_flags: UTF8)
      end
    end

    test "permits but reports filenames which collide on some filesystems" do
      assert_passes entry("Readme.txt"), entry("README.TXT"), entry("\u00E9.txt"), entry("e\u0301.txt"), entry("other.txt")
      assert_equal [:similar_filenames] * 2, @anomalies.map(&:kind)
      assert_equal ["README.TXT", "e\u0301.txt".b], @anomalies.map { |a| a.entry.filename }
    end

    test "permits but reports zero-width characters, unless they have a purpose" do
      assert_passes entry("a\u200Bb.txt"), entry("\uFEFFc.txt"), entry("\u{1F469}\u200D\u{1F4BB}.png")
      assert_equal [:invisible_characters] * 2, @anomalies.map(&:kind)
      assert_includes @anomalies.first.message, "u200B"
    end

    test "truncates the filename in the message" do
      error = assert_suspicious :path_traversal, entry("/" + "a" * 65_534)
      assert_operator error.message.bytesize, :<, 1024
      assert_includes error.message, "(65535 bytes)"
    end

    test "truncates the path component in the message" do
      error = assert_suspicious :path_traversal, entry("." * 65_535)
      assert_operator error.message.bytesize, :<, 1024
    end

    test "does not change the entry" do
      e = entry("\u00E9.txt", gp_flags: UTF8)
      filename_before = e.filename
      check!(e)
      assert_same filename_before, e.filename
      assert_equal Encoding::BINARY, e.filename.encoding
    end
  end

  context "duplicate_paths" do
    test "rejects the same file listed twice" do
      entries = [entry("a"), entry("b"), entry("a")]
      assert_suspicious :duplicate_paths, *entries, message: /already used/
      assert_passes(*entries, duplicate_paths: false)
    end

    test "rejects a file used as a directory, in any order" do
      assert_suspicious :duplicate_paths, entry("a/b"), entry("a/b/c/d"), message: /placed inside/
      assert_suspicious :duplicate_paths, entry("a/b/c/d"), entry("a/b"), message: /placed inside/
      assert_suspicious :duplicate_paths, entry("a/b"), entry("a/b/c/"), message: /placed inside/
    end

    test "finds the conflict when other names sort between the file and its contents" do
      others = ["a!", "a-b", "a.txt", "a b", "a\u00E9"].map { |filename| entry(filename, gp_flags: UTF8) }
      assert_suspicious :duplicate_paths, entry("a"), *others, entry("a/z")
    end

    test "rejects a file and a directory at the same path" do
      assert_suspicious :duplicate_paths, entry("a/"), entry("a"), message: /one is a file/
      assert_suspicious :duplicate_paths, entry("a"), entry("a/"), message: /one is a file/
    end

    test "permits the same directory listed more than once" do
      assert_passes entry("META-INF/"), entry("META-INF/a"), entry("META-INF/"), entry("META-INF/b")
    end

    test "permits names which only share a prefix or differ in case" do
      assert_passes entry("a"), entry("ab"), entry("a.d/f"), entry("A"), entry("b/a"), entry("b/")
    end

    test "sees through different spellings when the paths check is disabled" do
      ["/a/b", "a//b", "./a/b", "a/x/../b", "a\\b", "../a/b"].each do |filename|
        assert_suspicious :duplicate_paths, entry("a/b"), entry(filename), paths: false, path_traversal: false
      end
    end

    test "finishes quickly with deeply nested filenames" do
      entries = Array.new(100) { |i| entry("a/" * 32_000 + i.to_s) }
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      assert_passes(*entries)
      # Storing all the ancestors would take about 100 gigabytes
      assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 5
    end

    test "has linear performance depending on the entry count", parallel: false do
      entries = Array.new(1200) { |i| entry("dir#{i % 10}/sub/file#{i}.txt", mode: 0o100644) }
      assert_linear_complexity { |n| check!(*entries.first(n)) }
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

    test "permits but reports a file type which contradicts the trailing slash" do
      {"d/" => 0o100644, "f" => 0o040755}.each do |filename, mode|
        assert_passes entry(filename, mode: mode)
        assert_equal [:entry_type_mismatch], @anomalies.map(&:kind)
        assert_match(/trailing slash/, @anomalies.first.message)
      end
    end

    test "permits missing modes and missing file types" do
      assert_passes entry("f"), entry("d/"), entry("g", mode: 0o644), entry("e/", mode: 0o755)
    end

    test "permits regular modes, even the generous ones" do
      assert_passes entry("f", mode: 0o100777), entry("d/", mode: 0o040777), entry("g", mode: 0o100000)
    end

    test "only believes the mode from other hosts if it has a file type" do
      refute_predicate entry("f", mode: 0o004755, host: DOS), :special_permissions?
      assert_predicate entry("f", mode: 0o104755, host: DOS), :special_permissions?
    end

    test "permits entries without attributes" do
      e = entry("f")
      e.made_by = nil
      e.external_attrs = nil
      assert_passes e
      assert_type :file?, e
      assert_nil e.unix_permissions
    end
  end

  context "with honest archives" do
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

      entries = read(out.string)
      assert_equal 6, entries.length
      assert_passes(*entries)
    end

    test "permits the output of rubyzip" do
      out = Zip::OutputStream.write_buffer do |zip|
        zip.put_next_entry("dir/")
        zip.put_next_entry("dir/file.txt")
        zip.write("a")
      end
      assert_passes(*read(out.string))
    end

    test "permits entries recovered from local headers" do
      out = StringIO.new
      ZipKit::Streamer.open(out) do |zip|
        zip.add_stored_entry(filename: "dir/a.txt", size: 1, crc32: Zlib.crc32("a"))
        zip << "a"
      end
      out.rewind
      entries = ZipKit::FileReader.read_zip_straight_ahead(io: out, validate: false)
      assert_equal 1, entries.length
      assert_passes(*entries)
    end
  end
end
