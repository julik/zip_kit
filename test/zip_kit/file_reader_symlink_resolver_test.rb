require "test_helper"
require "tmpdir"
require_relative "../support/evil_path_zips"

class FileReaderSymlinkResolverTest < TestCase
  # Takes a Hash of filename => contents, and for symlinks filename => [target]
  def zip_with(files)
    entries = files.map do |filename, contents|
      contents.is_a?(Array) ? {filename: filename, body: contents.first, mode: 0o120777} : {filename: filename, body: contents}
    end
    StringIO.new(EvilPathZips.build(entries))
  end

  def realpath(files, filename = "link")
    io = zip_with(files)
    entries = ZipKit::FileReader.read_zip_structure(io: io)
    entry = entries.find { |e| e.filename == filename.b }
    ZipKit::FileReader::SymlinkResolver.new(entries: entries, io: io).realpath(entry)
  end

  def assert_unsafe(message, files, filename = "link")
    error = assert_raises(ZipKit::FileReader::UnsafeSymlink) { realpath(files, filename) }
    assert_match message, error.message
    assert_equal filename.b, error.entry.filename
    assert_equal :unsafe_symlink, error.kind
    refute_match(/validate:/, error.message) # There is no option to turn this off
  end

  test "resolves symlinks to files and directories in the archive" do
    assert_equal "a.txt", realpath("a.txt" => "a", "link" => ["a.txt"])
    assert_equal "a.txt", realpath("a.txt" => "a", "link" => ["./dir/.././a.txt"], "dir/" => "")
    assert_equal "dir", realpath("dir/" => "", "link" => ["dir"])
    assert_equal "dir", realpath("dir/a.txt" => "a", "link" => ["dir/"]) # does not have an entry of its own
    assert_equal "a.txt", realpath({"a.txt" => "a", "dir/sub/link" => ["../../a.txt"]}, "dir/sub/link")
    assert_equal ".", realpath({"dir/link" => [".."]}, "dir/link")
    assert_equal "r\u00E9sum\u00E9.txt".b, realpath("r\u00E9sum\u00E9.txt" => "a", "link" => ["r\u00E9sum\u00E9.txt"])
  end

  test "resolves the symlinks of a macOS framework" do
    framework = {
      "F.framework/Versions/A/Resources/Info.plist" => "<plist/>",
      "F.framework/Versions/A/F" => "binary",
      "F.framework/Versions/Current" => ["A"],
      "F.framework/Resources" => ["Versions/Current/Resources"],
      "F.framework/F" => ["Versions/Current/F"]
    }
    assert_equal "F.framework/Versions/A", realpath(framework, "F.framework/Versions/Current")
    assert_equal "F.framework/Versions/A/Resources", realpath(framework, "F.framework/Resources")
    assert_equal "F.framework/Versions/A/F", realpath(framework, "F.framework/F")
  end

  test "refuses symlinks which lead outside of the archive" do
    assert_unsafe(/absolute path "\/etc\/passwd"/, "link" => ["/etc/passwd"])
    assert_unsafe(/absolute path/, "link" => ["C:/Windows"])
    assert_unsafe(/absolute path/, "link" => ["\\\\server\\share"])
    assert_unsafe(/backslash/, "link" => ["..\\evil.txt"])
    assert_unsafe(/outside of the archive/, "link" => [".."])
    assert_unsafe(/outside of the archive/, {"dir/link" => ["../../evil.txt"]}, "dir/link")
    assert_unsafe(/outside of the archive/, "dir/a" => "a", "link" => ["dir/../../evil.txt"])
  end

  test "refuses a symlink which only leads outside of the archive because of another symlink" do
    # "a/../evil.txt" is "evil.txt" going by the looks of it
    assert_unsafe(/outside of the archive/, "a" => ["."], "evil.txt" => "", "link" => ["a/../evil.txt"])
    assert_unsafe(/outside of the archive/, "one/two" => "", "a" => ["one"], "evil.txt" => "", "link" => ["a/../../evil.txt"])
    assert_unsafe(/absolute path "\/etc"/, "a" => ["/etc"], "link" => ["a/passwd"])
  end

  test "refuses symlinks to something which is not in the archive" do
    assert_unsafe(/leads to "missing.txt", which is not in the archive/, "link" => ["missing.txt"])
    assert_unsafe(/leads to "dir\/missing.txt", which is not/, "dir/a" => "a", "link" => ["dir/missing.txt"])
    assert_unsafe(/through "a.txt", which is not a directory/, "a.txt" => "a", "link" => ["a.txt/../a.txt"])
    assert_unsafe(/empty target/, "link" => [""])
    assert_unsafe(/control characters/, "a.txt" => "", "link" => ["a.txt\0/../../evil"])
  end

  test "refuses circular symlinks and long chains of symlinks" do
    assert_unsafe(/in circles/, "link" => ["link"])
    assert_unsafe(/in circles/, "a" => ["link"], "link" => ["a"])
    assert_unsafe(/in circles/, "a/b" => "", "link" => ["link/../a"])

    chain = ->(length) { (1...length).to_h { |i| ["l#{i}", ["l#{i + 1}"]] }.merge("l#{length}" => ["a.txt"], "a.txt" => "a") }
    assert_equal "a.txt", realpath(chain.call(40), "l1")
    assert_unsafe(/more than 40 other symlinks/, chain.call(41), "l1")
    assert_unsafe(/more than 40 other symlinks/, chain.call(20_000), "l1")
  end

  test "does not read targets which are too large to be a path" do
    assert_unsafe(/longer than 4096 bytes/, "link" => ["a" * 4097])
  end

  test "applies the limit regardless of the order the symlinks get resolved in" do
    io = zip_with((1...41).to_h { |i| ["l#{i}", ["l#{i + 1}"]] }.merge("l41" => ["a.txt"], "a.txt" => "a"))
    entries = ZipKit::FileReader.read_zip_structure(io: io)
    resolver = ZipKit::FileReader::SymlinkResolver.new(entries: entries, io: io)
    entries.select(&:symlink?).drop(1).reverse_each { |e| assert_equal "a.txt", resolver.realpath(e) }
    assert_raises(ZipKit::FileReader::UnsafeSymlink) { resolver.realpath(entries.first) }
  end

  test "only accepts symlinks" do
    assert_raises(ArgumentError) { realpath({"a.txt" => "a"}, "a.txt") }
  end

  test "gives the target as it is in the archive" do
    io = zip_with("link" => ["../../etc/passwd"], "a.txt" => "a")
    link, file = ZipKit::FileReader.read_zip_structure(io: io)
    assert_equal "../../etc/passwd", link.symlink_target_from(io)
    assert_raises(ArgumentError) { file.symlink_target_from(io) }
  end

  test "agrees with the operating system" do
    random = Random.new(42)
    outcomes = Hash.new(0)
    300.times do
      files = {"f" => "", "d/f" => "", "d/e/f" => ""}
      %w[a b d/a d/e/b].each do |name|
        files[name] = [Array.new(random.rand(1..4)) { %w[a b d e f . .. ..].sample(random: random) }.join("/")]
      end

      Dir.mktmpdir do |outer|
        # Leave room above the root, so that nothing outside of the temporary directory gets looked at
        root = File.join(File.realpath(outer), "1/2/3/4/5/6/7/8/9/root")
        FileUtils.mkdir_p(File.join(root, "d/e"))
        files.each do |name, contents|
          contents.is_a?(Array) ? File.symlink(contents.first, File.join(root, name)) : File.write(File.join(root, name), contents)
        end

        files.each_key.select { |name| files[name].is_a?(Array) }.each do |name|
          expected = begin
            File.stat(File.join(root, name)) # realpath on macOS permits "file/..", but the kernel does not
            path = File.realpath(File.join(root, name))
            path = "#{path}/." if path == root
            path.start_with?(root + "/") ? path.delete_prefix(root + "/") : :unsafe
          rescue SystemCallError
            :unsafe
          end
          actual = begin
            realpath(files, name)
          rescue ZipKit::FileReader::UnsafeSymlink
            :unsafe
          end
          assert_equal expected, actual, "for #{name} in #{files.inspect}"
          outcomes[actual == :unsafe] += 1
        end
      end
    end
    assert_operator outcomes.values.min, :>, 100 # Both outcomes need to be represented
  end
end
