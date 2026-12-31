require "test_helper"

# Every anomaly on its own, without any archives. See file_reader_validation_test.rb for what the reader makes of them
class FileReaderAnomaliesTest < TestCase
  Anomaly = ZipKit::FileReader::Anomaly
  UTF8 = 0x0800
  SYMLINK = 0o120777

  def entry(filename = "a.txt", mode: 0, **attributes)
    ZipKit::FileReader::ZipEntry.new.tap do |e|
      e.filename = filename.b.freeze
      e.gp_flags = 0
      e.made_by = 3 << 8 | 52 # UNIX
      e.external_attrs = mode << 16
      e.storage_mode = 0
      attributes.each { |name, value| e.public_send("#{name}=", value) }
    end
  end

  def assert_detects(anomaly_class, message = //, entry: nil, **facts)
    anomalies = anomaly_class.detect_all(entry: entry, **facts)
    assert_equal [anomaly_class], anomalies.map(&:class)
    assert_match message, anomalies.first.message
    anomalies.first
  end

  def assert_detects_in(anomaly_class, *entries, message: //, offender: entries.last)
    anomaly = assert_detects(anomaly_class, message, entries: entries)
    assert_same offender, anomaly.entry
    anomaly
  end

  def refute_detects(anomaly_class, **facts)
    assert_equal [], anomaly_class.detect_all(**facts).map(&:message)
  end

  def refute_detects_in(anomaly_class, *entries)
    refute_detects(anomaly_class, entries: entries)
  end

  context "CompetingCentralDirectories" do
    test "needs several usable EOCD records" do
      assert_detects Anomaly::CompetingCentralDirectories, /at offsets 10, 90/, usable_eocd_offsets: [10, 90]
      refute_detects Anomaly::CompetingCentralDirectories, usable_eocd_offsets: [90]
      refute_detects Anomaly::CompetingCentralDirectories, usable_eocd_offsets: []
    end
  end

  context "HiddenCentralDirectory" do
    test "needs another EOCD record which leads to files" do
      assert_detects Anomaly::HiddenCentralDirectory, /says that it is empty, but .+ at offset 90/, hidden_eocd_offset: 90
      refute_detects Anomaly::HiddenCentralDirectory, hidden_eocd_offset: nil
    end
  end

  context "MultipleEOCDRecords" do
    test "counts everything which looks like an EOCD record" do
      assert_detects Anomaly::MultipleEOCDRecords, /There are 2 possible/, eocd_offsets: [10, 90]
      refute_detects Anomaly::MultipleEOCDRecords, eocd_offsets: [90]
    end
  end

  context "EOCDCommentSizeMismatch" do
    test "compares the declared comment size with what follows the record" do
      assert_detects Anomaly::EOCDCommentSizeMismatch, /should take 0 bytes .+ there are 1024 bytes/, declared_comment_size: 0, actual_comment_size: 1024
      assert_detects Anomaly::EOCDCommentSizeMismatch, /missing its last 1 bytes/, declared_comment_size: nil, actual_comment_size: -1
      refute_detects Anomaly::EOCDCommentSizeMismatch, declared_comment_size: 5, actual_comment_size: 5
    end
  end

  context "TooManyEOCDRecords" do
    test "permits as many as we examine" do
      assert_detects Anomaly::TooManyEOCDRecords, /has 3 end of central/, eocd_offsets: [1, 2, 3], max_eocd_candidates: 2
      refute_detects Anomaly::TooManyEOCDRecords, eocd_offsets: [1, 2], max_eocd_candidates: 2
    end
  end

  context "IncompleteRecovery" do
    test "permits to stop at the central directory, or at the EOCD if there are no entries" do
      ["PK\x01\x02", "PK\x06\x06", "PK\x05\x06"].each do |signature|
        refute_detects Anomaly::IncompleteRecovery, entries: [], stopped_at: 0, following_signature: signature.b
      end
    end

    test "names the last entry, if there is one" do
      last = entry("b.txt")
      anomaly = assert_detects Anomaly::IncompleteRecovery, /at offset 90. The entry "b.txt" .+ likely incomplete/, entries: [entry, last], stopped_at: 90, following_signature: "abcd"
      assert_same last, anomaly.entry
      [nil, "PK"].each do |bytes|
        assert_detects Anomaly::IncompleteRecovery, /at offset 0. There can be more/, entries: [], stopped_at: 0, following_signature: bytes
      end
    end
  end

  context "Zip64EOCDMismatch" do
    test "yields one anomaly per field, and ignores the overflow values" do
      anomalies = Anomaly::Zip64EOCDMismatch.detect_all(standard_eocd_values: [1, 2, 3], zip64_eocd_values: [1, 20, 30])
      assert_equal 2, anomalies.length
      assert_match(/central directory offset is 2 .+ but 20/, anomalies.first.message)

      refute_detects Anomaly::Zip64EOCDMismatch, standard_eocd_values: [0xFFFF, 0xFFFFFFFF, 0xFFFFFFFF], zip64_eocd_values: [1, 2, 3]
      refute_detects Anomaly::Zip64EOCDMismatch, standard_eocd_values: nil, zip64_eocd_values: nil
    end
  end

  context "TooManyEntries" do
    test "permits as many as the limit" do
      assert_detects Anomaly::TooManyEntries, /at least 11 entries, and the limit is 10/, num_entries: 11, limit: 10
      refute_detects Anomaly::TooManyEntries, num_entries: 10, limit: 10
      refute_detects Anomaly::TooManyEntries, num_entries: 11, limit: nil
    end
  end

  context "SpoofedEntryCount" do
    test "needs 46 bytes per entry" do
      assert_detects Anomaly::SpoofedEntryCount, /cannot hold that many/, num_entries: 2, central_directory_space: 91
      refute_detects Anomaly::SpoofedEntryCount, num_entries: 2, central_directory_space: 92
      refute_detects Anomaly::SpoofedEntryCount, num_entries: 0, central_directory_space: 0
    end
  end

  context "OversizedCentralDirectory" do
    test "permits as much as the limit" do
      assert_detects Anomaly::OversizedCentralDirectory, /takes up 11 bytes/, central_directory_size: 11, limit: 10
      refute_detects Anomaly::OversizedCentralDirectory, central_directory_size: 10, limit: 10
      refute_detects Anomaly::OversizedCentralDirectory, central_directory_size: 11, limit: nil
    end
  end

  context "PlantedCentralDirectory" do
    test "needs a second central directory" do
      assert_detects Anomaly::PlantedCentralDirectory, /offset 10 .+ at 90/, central_directory_location: 10, second_central_directory_location: 90
      refute_detects Anomaly::PlantedCentralDirectory, central_directory_location: 10, second_central_directory_location: nil
    end
  end

  context "ExcessCentralDirectoryEntries" do
    test "looks for the signature of another entry" do
      assert_detects Anomaly::ExcessCentralDirectoryEntries, /after the 3 entries/, num_entries: 3, following_signature: "PK\x01\x02".b
      ["PK\x05\x06".b, "PK".b, nil].each { |bytes| refute_detects Anomaly::ExcessCentralDirectoryEntries, num_entries: 3, following_signature: bytes }
    end
  end

  context "SpoofedSize" do
    test "wants the sizes of stored entries to be equal, unless they are encrypted" do
      assert_detects_in Anomaly::SpoofedSize, entry(compressed_size: 5, uncompressed_size: 6), message: /stored without compression/
      refute_detects_in Anomaly::SpoofedSize, entry(compressed_size: 5, uncompressed_size: 5)
      refute_detects_in Anomaly::SpoofedSize, entry(compressed_size: 17, uncompressed_size: 5, gp_flags: 1)
    end

    test "knows how much deflate can output" do
      assert_detects_in Anomaly::SpoofedSize, entry(storage_mode: 8, compressed_size: 10, uncompressed_size: 10_321), message: /at most 10320/
      refute_detects_in Anomaly::SpoofedSize, entry(storage_mode: 8, compressed_size: 10, uncompressed_size: 10_320)
    end
  end

  context "OverlappingEntries" do
    def at(offset, size, data_at: offset + 40, filename: "at-#{offset}")
      entry(filename, local_file_header_offset: offset, compressed_size: size, compressed_data_offset: data_at)
    end

    test "permits adjacent entries, in any order and right up to the central directory" do
      entries = [at(50, 5), at(0, 10), at(95, 5)]
      refute_detects Anomaly::OverlappingEntries, entries: entries, central_directory_location: 140
      refute_detects Anomaly::OverlappingEntries, entries: entries
    end

    test "detects an overlap of a single byte" do
      inside = at(49, 5)
      anomaly = assert_detects Anomaly::OverlappingEntries, /starts at offset 49, inside of the entry "at-0" which ends at 50/, entries: [inside, at(0, 10)]
      assert_same inside, anomaly.entry
      assert_detects Anomaly::OverlappingEntries, /ends at offset 50, but the central directory starts at 49/, entries: [at(0, 10)], central_directory_location: 49
    end

    test "detects repeats, and entries inside of the central directory" do
      assert_detects Anomaly::OverlappingEntries, /both use the local header at offset 0/, entries: [at(0, 10), at(0, 10)]
      assert_detects Anomaly::OverlappingEntries, /inside of its own central directory/, entries: [at(60, 0)], central_directory_location: 60
    end

    test "yields every entry inside of a large one" do
      entries = [at(0, 1000), at(100, 5), at(300, 5), at(2000, 5)]
      assert_equal entries.values_at(1, 2), Anomaly::OverlappingEntries.detect_all(entries: entries).map(&:entry)
    end

    test "assumes the smallest possible local header if it has not been read" do
      without_data_offset = ->(offset, size) { entry(local_file_header_offset: offset, compressed_size: size) }
      assert_detects Anomaly::OverlappingEntries, entries: [without_data_offset.call(0, 10), without_data_offset.call(39, 10)]
      refute_detects Anomaly::OverlappingEntries, entries: [without_data_offset.call(0, 10), without_data_offset.call(40, 10)]
    end
  end

  context "CompressionBomb" do
    test "looks at single entries and at the entire archive, above the threshold" do
      limits = {max_ratio: 10, threshold: 1000}
      sized = ->(compressed, uncompressed) { entry(compressed_size: compressed, uncompressed_size: uncompressed) }

      anomaly = assert_detects Anomaly::CompressionBomb, /The entry "a.txt" expands from 100 to 1001/, entries: [sized.call(100, 1001), sized.call(5000, 5000)], **limits
      refute_nil anomaly.entry
      anomaly = assert_detects Anomaly::CompressionBomb, /The archive expands from 100 to 1200/, entries: [sized.call(50, 600), sized.call(50, 600)], **limits
      assert_nil anomaly.entry

      refute_detects Anomaly::CompressionBomb, entries: [sized.call(1, 1000)], **limits
      refute_detects Anomaly::CompressionBomb, entries: [sized.call(200, 2000)], **limits
      refute_detects Anomaly::CompressionBomb, entries: [sized.call(1, 9999)], max_ratio: nil, threshold: 1000
      assert_equal 2, Anomaly::CompressionBomb.detect_all(entries: [sized.call(1, 11)], max_ratio: 10, threshold: nil).length
    end
  end

  context "ExcessiveUncompressedSize" do
    test "adds up all of the entries" do
      entries = [entry(uncompressed_size: 5), entry(uncompressed_size: 6)]
      assert_detects Anomaly::ExcessiveUncompressedSize, /declares 11 bytes/, entries: entries, limit: 10
      refute_detects Anomaly::ExcessiveUncompressedSize, entries: entries, limit: 11
      refute_detects Anomaly::ExcessiveUncompressedSize, entries: entries, limit: nil
    end
  end

  context "UnicodePathMismatch" do
    test "does not mind if the standard filename is in a legacy encoding" do
      assert_detects_in Anomaly::UnicodePathMismatch, entry("a.txt", unicode_path: "evil.exe"), message: /called "evil.exe"/
      refute_detects_in Anomaly::UnicodePathMismatch, entry("a.txt", unicode_path: "a.txt"), entry("a.txt"), entry("\x82.txt", unicode_path: "\u00E9.txt".b)
    end
  end

  context "LocalHeaderMismatch" do
    def header(filename = "a.txt", **attributes)
      entry(filename, compressed_size: 5, uncompressed_size: 5, **attributes)
    end

    test "names everything which is different" do
      message = /filename is "a.txt", but "b.txt".+storage mode is 0, but 8.+uncompressed size is 5, but 9/
      anomaly = assert_detects Anomaly::LocalHeaderMismatch, message, entry: header, local_header: header("b.txt", storage_mode: 8, uncompressed_size: 9)
      assert_equal "a.txt", anomaly.entry.filename
      refute_detects Anomaly::LocalHeaderMismatch, entry: header, local_header: header
    end

    test "does not mind missing sizes if there is a data descriptor" do
      refute_detects Anomaly::LocalHeaderMismatch, entry: header, local_header: header(compressed_size: 0, uncompressed_size: 0, gp_flags: 8)
    end
  end

  context "UncompressedSizeMismatch" do
    test "compares with the declared size" do
      assert_detects Anomaly::UncompressedSizeMismatch, /inflates to 4 bytes/, entry: entry(uncompressed_size: 5), actual_uncompressed_size: 4
      refute_detects Anomaly::UncompressedSizeMismatch, entry: entry(uncompressed_size: 5), actual_uncompressed_size: 5
    end
  end

  context "ChecksumMismatch" do
    test "compares with the declared CRC32" do
      assert_detects Anomaly::ChecksumMismatch, /is 0x0000000A.+should be 0x0000000B/, entry: entry(crc32: 11), actual_crc32: 10
      refute_detects Anomaly::ChecksumMismatch, entry: entry(crc32: 11), actual_crc32: 11
    end
  end

  context "ExcessCompressedData" do
    test "compares the lower 32 bits, since zlib can wrap around" do
      assert_detects Anomaly::ExcessCompressedData, /ends after 4 bytes/, entry: entry(compressed_size: 5), actual_compressed_size: 4
      refute_detects Anomaly::ExcessCompressedData, entry: entry(compressed_size: 5), actual_compressed_size: 5
      refute_detects Anomaly::ExcessCompressedData, entry: entry(compressed_size: 2**32 + 5), actual_compressed_size: 5
    end
  end

  context "PathTraversal" do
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
      "~" => /home directory/,
      "~root" => /home directory/,
      "..\u2215f" => /turns into/,
      "\u2044etc" => /turns into/,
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
      test "detects #{filename.dump}" do
        assert_detects_in Anomaly::PathTraversal, entry(filename), message: message
      end
    end

    test "applies to filenames in any encoding" do
      ["../\u00E9.txt", "../\x82.txt", "/\u00E9.txt", "\u00E9/../../f"].each { |filename| assert_detects_in Anomaly::PathTraversal, entry(filename) }
    end

    test "permits filenames which merely contain dots, percent signs and compatibility characters" do
      [
        "a..b", "..a/f", "a/b..", "...a", "100%.txt", "a%20b", "a%2eb", "a%2fb", "%2e", "%2e%2ea", "\u2026and more.txt",
        "\uFF21\uFF0F\uFF22.txt", "\uFF0Egit", "caf\u00E9%", ".git/config", "~$report.docx", "~backup.txt", "dir/~/f", "dir/~root", "a\u2215b", "12:30.log"
      ].each { |filename| refute_detects_in Anomaly::PathTraversal, entry(filename) }
    end

    test "knows every character which normalizes to nothing but dots and slashes" do
      lookalikes = Anomaly::PathTraversal.const_get(:LOOKALIKES)
      (0x80..0xFFFF).each do |codepoint|
        next if (0xD800..0xDFFF).cover?(codepoint)
        character = [codepoint].pack("U")
        normalized = character.unicode_normalize(:nfkc)
        assert_equal normalized, lookalikes[character], character.dump if normalized.match?(%r{\A[./\\]+\z})
      end
    end

    test "truncates what it quotes" do
      anomaly = assert_detects_in Anomaly::PathTraversal, entry("/" + "a" * 65_534), message: /\(65535 bytes\)/
      assert_operator anomaly.message.bytesize, :<, 1024
      ["." * 65_535, "%2e%2e/" * 9_000].each do |filename|
        assert_operator assert_detects_in(Anomaly::PathTraversal, entry(filename)).message.bytesize, :<, 1024
      end
    end
  end

  context "WriteThroughSymlink" do
    test "detects everything at or below the path of the symlink" do
      link = entry("dir/link", mode: SYMLINK)
      others = [entry("dir/link!"), entry("dir/link-a/f"), entry("dir/linka"), entry("dir/a")]
      ["dir/link/f", "dir/link/a/b/f", "dir/link", "dir/LINK/f", "DIR/Link", "dir/link/"].each do |filename|
        through = entry(filename)
        assert_detects_in Anomaly::WriteThroughSymlink, through, link, *others, offender: through, message: /_through_ the symbolic link "dir\/link"/
        assert_detects_in Anomaly::WriteThroughSymlink, link, *others, through
      end
      assert_detects_in Anomaly::WriteThroughSymlink, entry("\u00E9", mode: SYMLINK), entry("e\u0301/f")
    end

    test "yields every such entry" do
      entries = [entry("link", mode: SYMLINK), entry("link/a"), entry("link/b", mode: SYMLINK), entry("link/c")]
      assert_equal entries.drop(1), Anomaly::WriteThroughSymlink.detect_all(entries: entries).map(&:entry)
    end

    test "permits entries next to symlinks" do
      refute_detects_in Anomaly::WriteThroughSymlink, entry("a/link", mode: SYMLINK), entry("a/link2/f"), entry("a/linked"),
        entry("a/link.txt"), entry("link/f"), entry("b", mode: SYMLINK)
    end
  end

  context "UnsafeFilename" do
    {
      "" => /empty filename/,
      "a\0b" => /NUL byte/,
      "a\tb" => /0x09/,
      "a\x7Fb" => /0x7F/
    }.each do |filename, message|
      test "detects #{filename.dump}" do
        assert_detects_in Anomaly::UnsafeFilename, entry(filename), message: message
      end
    end

    test "detects Unicode control characters and text direction overrides" do
      ["\u0085", "\u009B", "\u2028", "\u2029"].each do |character|
        assert_detects_in Anomaly::UnsafeFilename, entry("a#{character}b"), message: /control character U\+/
      end
      ["\u202A", "\u202E", "\u2066", "\u2069"].each do |character|
        anomaly = assert_detects_in Anomaly::UnsafeFilename, entry("a#{character}b"), message: /text direction control U\+/
        refute_includes anomaly.message, character
      end
    end

    test "detects long runs of combining characters" do
      assert_detects_in Anomaly::UnsafeFilename, entry("a" + "\u0301" * 31), message: /more than 30 combining characters/
      refute_detects_in Anomaly::UnsafeFilename, entry("a" + "\u0301" * 30)
    end

    test "permits unusual but harmless filenames" do
      [
        "a", "dir/", "dir/sub/file.txt", ".hidden", ".git/config", "..data/f", "a..b", "file.", "a b/c d", " leading", "aux.c", "Foo::Bar.3pm",
        "$HOME", "-rf", "a/b../c", "\u00E9.txt", "e\u0301.txt", "\u65E5\u672C\u8A9E/", "\u{1F469}\u200D\u{1F4BB}.png", "\u05D0\u200F.txt", "r\x82sum\x82.txt"
      ].each do |filename|
        [Anomaly::UnsafeFilename, Anomaly::BackslashInFilename, Anomaly::RedundantPathComponent].each do |anomaly_class|
          refute_detects_in anomaly_class, entry(filename)
        end
      end
    end

    test "leaves what is up to the other anomalies alone" do
      ["dir\\file.txt", "./a", "a//f"].each { |filename| refute_detects_in Anomaly::UnsafeFilename, entry(filename) }
    end
  end

  test "BackslashInFilename detects backslashes" do
    assert_detects_in Anomaly::BackslashInFilename, entry("dir\\file.txt"), message: /backslash/
  end

  test "RedundantPathComponent detects empty and current directory components" do
    [".", "./", "./f", "a/./f", "a/."].each do |filename|
      assert_detects_in Anomaly::RedundantPathComponent, entry(filename), message: /has a "\." path component/
    end
    ["a//f", "a//"].each do |filename|
      assert_detects_in Anomaly::RedundantPathComponent, entry(filename), message: /has an empty path component/
    end
  end

  context "UnknownFilenameEncoding" do
    test "detects a legacy encoding" do
      assert_detects_in Anomaly::UnknownFilenameEncoding, entry("r\x82sum\x82.txt"), message: /neither ASCII nor valid UTF-8/
    end

    test "detects filenames which have the UTF-8 flag but are not UTF-8" do
      ["\xE9.txt", "..\xC0\xAFf", "\xED\xA0\x80"].each do |filename|
        assert_detects_in Anomaly::UnknownFilenameEncoding, entry(filename, gp_flags: UTF8), message: /not valid UTF-8/
      end
    end

    test "permits UTF-8 with and without the flag" do
      ["a.txt", "\u00E9.txt", "\u65E5\u672C\u8A9E/"].each do |filename|
        refute_detects_in Anomaly::UnknownFilenameEncoding, entry(filename), entry(filename, gp_flags: UTF8)
      end
    end
  end

  context "ConflictingPaths" do
    test "detects the same file listed twice" do
      repeated = entry("a")
      assert_detects_in Anomaly::ConflictingPaths, entry("a"), entry("b"), repeated, message: /already used/
    end

    test "detects a file used as a directory, in any order" do
      [["a/b", "a/b/c/d"], ["a/b/c/d", "a/b"], ["a/b", "a/b/c/"]].each do |filenames|
        assert_detects_in Anomaly::ConflictingPaths, *filenames.map { |filename| entry(filename) }, message: /placed inside/
      end
    end

    test "finds the conflict when other names sort between the file and its contents" do
      others = ["a!", "a-b", "a.txt", "a b", "a\u00E9"].map { |filename| entry(filename) }
      assert_detects_in Anomaly::ConflictingPaths, entry("a"), *others, entry("a/z")
    end

    test "detects a file and a directory at the same path" do
      assert_detects_in Anomaly::ConflictingPaths, entry("a/"), entry("a"), message: /one is a file/
      assert_detects_in Anomaly::ConflictingPaths, entry("a"), entry("a/"), message: /one is a file/
    end

    test "yields every entry which conflicts" do
      entries = ["a", "a/b", "a/b", "a/c/", "b"].map { |filename| entry(filename) }
      assert_equal entries.values_at(1, 2, 2, 3), Anomaly::ConflictingPaths.detect_all(entries: entries).map(&:entry)
    end

    test "sees through different spellings" do
      ["/a/b", "a//b", "./a/b", "a/x/../b", "a\\b", "../a/b"].each do |filename|
        assert_detects_in Anomaly::ConflictingPaths, entry("a/b"), entry(filename)
      end
    end

    test "permits the same directory listed more than once" do
      refute_detects_in Anomaly::ConflictingPaths, entry("META-INF/"), entry("META-INF/a"), entry("META-INF/"), entry("META-INF/b")
    end

    test "permits names which only share a prefix or differ in case" do
      refute_detects_in Anomaly::ConflictingPaths, entry("a"), entry("ab"), entry("a.d/f"), entry("A"), entry("b/a"), entry("b/")
    end

    test "finishes quickly with deeply nested filenames" do
      entries = Array.new(100) { |i| entry("a/" * 32_000 + i.to_s) }
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      refute_detects_in Anomaly::ConflictingPaths, *entries
      # Storing all the ancestors would take about 100 gigabytes
      assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 5
    end
  end

  context "EntryTypeMismatch" do
    test "detects a file type which contradicts the trailing slash" do
      assert_detects_in Anomaly::EntryTypeMismatch, entry("d/", mode: 0o100644), message: /has a trailing slash/
      assert_detects_in Anomaly::EntryTypeMismatch, entry("f", mode: 0o040755), message: /has no trailing slash/
    end

    test "permits missing attributes and missing file types" do
      refute_detects_in Anomaly::EntryTypeMismatch, entry("f"), entry("d/"), entry("g", mode: 0o644), entry("e/", mode: 0o755),
        entry("f", mode: 0o100777), entry("d/", mode: 0o040777), entry("n", made_by: nil, external_attrs: nil)
    end
  end

  context "DirectoryWithContents" do
    test "needs both a directory and contents" do
      assert_detects_in Anomaly::DirectoryWithContents, entry("d/", uncompressed_size: 5), message: /has 5 bytes of data/
      refute_detects_in Anomaly::DirectoryWithContents, entry("d/", uncompressed_size: 0), entry("f", uncompressed_size: 5), entry("d/")
      # An empty deflate stream still takes 2 bytes
      refute_detects_in Anomaly::DirectoryWithContents, entry("d/", storage_mode: 8, compressed_size: 2, uncompressed_size: 0)
    end
  end

  context "UnportableFilename" do
    {
      "NUL" => /device NUL/, "dir/con.txt" => /device CON/, "aux/f" => /device AUX/, "lpt1 .txt" => /device LPT1/, "COM1:" => /device COM1/,
      "a.txt:evil.exe" => /alternate data stream/, "link::$INDEX_ALLOCATION/f" => /alternate data stream/,
      "link./f" => /ends with a dot or a space/, "a.exe " => /ends with a dot or a space/, "a/ /f" => /ends with a dot or a space/
    }.each do |filename, message|
      test "detects #{filename.inspect}" do
        assert_detects_in Anomaly::UnportableFilename, entry(filename), message: message
      end
    end

    test "permits names which only resemble those" do
      ["console.log", "null", "com10", "dir.d/f", ".con", "a b/c", "auxiliary/f", "\u00E9.txt", "d/", "a/../f", "./f"].each do |filename|
        refute_detects_in Anomaly::UnportableFilename, entry(filename)
      end
    end
  end

  context "InvisibleCharacters" do
    test "detects zero-width characters, unless they have a purpose" do
      assert_detects_in Anomaly::InvisibleCharacters, entry("a\u200Bb.txt"), message: /a\\u200Bb/
      assert_detects_in Anomaly::InvisibleCharacters, entry("\uFEFFc.txt")
      refute_detects_in Anomaly::InvisibleCharacters, entry("\u{1F469}\u200D\u{1F4BB}.png"), entry("a"), entry("\x82")
    end
  end

  test "quotes filenames as valid UTF-8 whatever is in them" do
    {
      "a.txt" => '"a.txt"', "\u00E9.txt" => "\"\u00E9.txt\"", "\u00E9\xE9.txt" => "\"\u00E9\uFFFD.txt\"", "\xFF\xFE" => "\"\uFFFD\uFFFD\"",
      "\xED\xA0\x80" => "\"\uFFFD\uFFFD\uFFFD\"", "a\n\e[2J" => '"a\n\e[2J"', "a\u202Eb" => '"a\u202Eb"',
      "\u00E9" * 200 => "\"#{"\u00E9" * 128}\"... (400 bytes)"
    }.each do |filename, quoted|
      # `inspect` escapes everything outside of ASCII if the locale does not have it
      quoted = quoted.gsub(/[\u00E9\uFFFD]/) { |character| character.inspect[1..-2] }
      assert_equal quoted, Anomaly.quote(filename.b.freeze), filename.dump
    end

    random = Random.new(42)
    200.times do
      message = Anomaly::UnsafeFilename.detect_all(entries: [entry("\0" + random.bytes(random.rand(300)))]).first.message
      assert_equal [Encoding::UTF_8, true], [message.encoding, message.valid_encoding?]
      refute_match(/[\x00-\x1F]/, message)
    end
  end

  test "UnsupportedEntry detects what can't be extracted" do
    assert_detects_in Anomaly::UnsupportedEntry, entry("a.txt", gp_flags: 1), message: /"a.txt" can't be extracted: The entry is encrypted/
    assert_detects_in Anomaly::UnsupportedEntry, entry("a.txt", storage_mode: 14), message: /storage mode for reading - 14/
    refute_detects_in Anomaly::UnsupportedEntry, entry(storage_mode: 0), entry(storage_mode: 8)
  end

  context "CasefoldConflict" do
    def conflicts(*filenames)
      Anomaly::CasefoldConflict.detect_all(entries: filenames.map { |filename| entry(filename) }).map { |anomaly| anomaly.entry.filename.dup.force_encoding("UTF-8") }
    end

    test "detects filenames which only differ in case" do
      assert_equal ["README.TXT", "readme.txt"], conflicts("Readme.txt", "other.txt", "README.TXT", "readme.txt")
      assert_equal ["DOCS/A"], conflicts("docs/a", "DOCS/A")
    end

    test "detects a file where a directory needs to be" do
      assert_equal ["bin"], conflicts("BIN/sh", "bin")
      assert_equal ["Bin/"], conflicts("bin", "Bin/")
      assert_equal ["\u00C9/a/b"], conflicts("e\u0301/A", "\u00C9/a/b")
    end

    # What APFS and HFS+ do with these has been tried out by creating the files
    test "compares filenames the way the filesystems of macOS do" do
      [
        ["\u00E9", "e\u0301"], ["\u00C9", "e\u0301"], ["\u1FE7", "\u03A5\u0308\u0342"], ["\uAC00", "\u1100\u1161"], # composition
        ["stra\u00DFe", "STRASSE"], ["\uFB01", "FI"], ["\u212A", "k"], ["\u03C2", "\u03A3"], ["\u0130", "i\u0307"], # APFS only
        ["a\u200Db", "ab"], ["\uFEFFa", "A"], [".g\u200Cit/config", ".git/config"] # HFS+ only
      ].each { |first, second| assert_equal [second], conflicts(first, second), [first, second].map(&:dump).inspect }

      # Compatibility characters, a dotless i and a zero-width space are not the same as what they look like
      assert_equal [], conflicts("\uFF21", "a", "\u0131", "i", "\u2460", "1", "b\u200Bc", "bc")
    end

    test "leaves directories, and what conflicts everywhere, alone" do
      assert_equal [], conflicts("Docs/", "docs/", "Docs/a", "docs/b", "DOCS/c/d")
      assert_equal [], conflicts("a", "a", "b", "b/c", "\x82", "\x83")
      assert_equal ["A"], conflicts("a", "a", "A")
    end
  end

  test "all of them have linear performance depending on the entry count", parallel: false do
    entries = Array.new(1200) { |i| entry("dir#{i % 10}/sub/file#{i}.txt", mode: 0o100644, compressed_size: 0, uncompressed_size: 0, local_file_header_offset: i * 100) }
    assert_linear_complexity do |n|
      ZipKit::FileReader.const_get(:AnomalyDetector)::ENTRIES.each do |anomaly_class|
        anomaly_class.detect_all(entries: entries.first(n), **anomaly_class.default_settings)
      end
    end
  end

  test "none of them takes long for filenames made to be slow" do
    ["\u0301\u0316", "\uFF9E", "%25", "../", ". ", "~", "\u2025", ":", "a "].each do |repeated|
      e = entry("a" + repeated * (65_000 / repeated.bytesize), compressed_size: 0, uncompressed_size: 0, local_file_header_offset: 0)
      link = entry("a", mode: SYMLINK, compressed_size: 0, uncompressed_size: 0, local_file_header_offset: 100)
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      ZipKit::FileReader.const_get(:AnomalyDetector)::ENTRIES.each do |anomaly_class|
        anomaly_class.detect_all(entries: [e, link], **anomaly_class.default_settings)
      end
      # Normalizing the first one takes about half a minute
      assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 2, repeated.dump
    end
  end

  test "none of them changes the entry" do
    e = entry("\u00E9.txt", gp_flags: UTF8, compressed_size: 0, uncompressed_size: 0, local_file_header_offset: 0)
    filename_before = e.filename
    ZipKit::FileReader.const_get(:AnomalyDetector)::ENTRIES.each do |anomaly_class|
      anomaly_class.detect_all(entries: [e, e], **anomaly_class.default_settings)
    end
    assert_same filename_before, e.filename
    assert_equal Encoding::BINARY, e.filename.encoding
  end
end
