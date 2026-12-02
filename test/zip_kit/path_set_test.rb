require "test_helper"

class PathSetTest < TestCase
  def path_set
    @path_set ||= ZipKit::PathSet.new
  end

  test "allows adding multiple files" do
    assert_nothing_raised do
      path_set.add_file_path("foo.txt")
      path_set.add_file_path("bar.txt")
      path_set.add_file_path("baz.txt")
      path_set.add_directory_path("subdir")
    end

    ["foo.txt", "bar.txt", "baz.txt", "subdir"].each { |path| assert_includes path_set, path }
  end

  test "does not raise when a directory gets added twice" do
    assert_nothing_raised do
      path_set.add_directory_path("subdir")
      path_set.add_directory_path("subdir")
    end

    assert_includes path_set, "subdir"
  end

  test "raises when a file would clobber a directory" do
    path_set.add_directory_path("maybe-dir-maybe-file")
    assert_raises(ZipKit::PathSet::FileClobbersDirectory) do
      path_set.add_file_path("maybe-dir-maybe-file")
    end
  end

  test "raises when a directory would clobber a file" do
    path_set.add_file_path("maybe-dir-maybe-file")
    assert_raises(ZipKit::PathSet::DirectoryClobbersFile) do
      path_set.add_directory_path("maybe-dir-maybe-file")
    end
  end

  test "raises when a file would clobber a directory to create its implicit subtree" do
    path_set.add_file_path("a/b/c/d/e/f")
    assert_raises(ZipKit::PathSet::DirectoryClobbersFile) do
      path_set.add_file_path("a/b/c/d/e/f/g")
    end
  end

  test "raises when a directory would clobber a file to create its implicit subtree" do
    path_set.add_file_path("a/b/c/d/e/f")
    assert_raises(ZipKit::PathSet::DirectoryClobbersFile) do
      path_set.add_directory_path("a/b/c/d/e/f/g")
    end
  end

  test "names both paths when a file is added at a path which is already a directory" do
    path_set.add_directory_path("about")
    error = assert_raises(ZipKit::PathSet::FileClobbersDirectory) do
      path_set.add_file_path("about")
    end
    assert_equal "about", error.path
    assert_equal "about", error.conflicting_path
    assert_equal '"about" is already a directory in the archive, so it cannot be added as a file', error.message
  end

  test "names both paths when a file is added at a path which is already a directory created implicitly" do
    path_set.add_file_path("a/b/c/d.txt")
    error = assert_raises(ZipKit::PathSet::FileClobbersDirectory) do
      path_set.add_file_path("a/b")
    end
    assert_equal "a/b", error.path
    assert_equal "a/b", error.conflicting_path
    assert_equal '"a/b" is already a directory in the archive, so it cannot be added as a file', error.message
  end

  test "names the file as the conflicting path when a file is added inside it" do
    path_set.add_file_path("about")
    error = assert_raises(ZipKit::PathSet::DirectoryClobbersFile) do
      path_set.add_file_path("about/index.html")
    end
    assert_equal "about/index.html", error.path
    assert_equal "about", error.conflicting_path
    assert_equal '"about" is already a file in the archive, so "about/index.html" cannot be placed inside it', error.message
  end

  test "names the nested ancestor file as the conflicting path when a file is added deeper inside it" do
    path_set.add_file_path("a/b/c")
    error = assert_raises(ZipKit::PathSet::DirectoryClobbersFile) do
      path_set.add_file_path("a/b/c/d.txt")
    end
    assert_equal "a/b/c/d.txt", error.path
    assert_equal "a/b/c", error.conflicting_path
    assert_equal '"a/b/c" is already a file in the archive, so "a/b/c/d.txt" cannot be placed inside it', error.message
  end

  test "names both paths when the same file is added twice" do
    path_set.add_file_path("docs/readme.txt")
    error = assert_raises(ZipKit::PathSet::Conflict) do
      path_set.add_file_path("docs/readme.txt")
    end
    assert_instance_of ZipKit::PathSet::Conflict, error
    assert_equal "docs/readme.txt", error.path
    assert_equal "docs/readme.txt", error.conflicting_path
    assert_equal '"docs/readme.txt" is already a file in the archive, so it cannot be added again', error.message
  end

  test "names both paths when a directory is added at a path which is already a file" do
    path_set.add_file_path("about")
    error = assert_raises(ZipKit::PathSet::DirectoryClobbersFile) do
      path_set.add_directory_path("about")
    end
    assert_equal "about", error.path
    assert_equal "about", error.conflicting_path
    assert_equal '"about" is already a file in the archive, so it cannot be added as a directory', error.message
  end

  test "treats a trailing slash as the same directory when it is already a file" do
    path_set.add_file_path("about")
    error = assert_raises(ZipKit::PathSet::DirectoryClobbersFile) do
      path_set.add_directory_or_file_path("about/")
    end
    assert_equal "about/", error.path
    assert_equal "about", error.conflicting_path
    assert_equal '"about" is already a file in the archive, so it cannot be added as a directory', error.message
  end

  test "names the ancestor file as the conflicting path when a directory is added inside it" do
    path_set.add_file_path("a/b")
    error = assert_raises(ZipKit::PathSet::DirectoryClobbersFile) do
      path_set.add_directory_path("a/b/c/d")
    end
    assert_equal "a/b/c/d", error.path
    assert_equal "a/b", error.conflicting_path
    assert_equal '"a/b" is already a file in the archive, so "a/b/c/d" cannot be placed inside it', error.message
  end

  test "keeps the set unchanged for the path which raised" do
    path_set.add_file_path("about")
    assert_raises(ZipKit::PathSet::DirectoryClobbersFile) { path_set.add_file_path("about/index.html") }
    refute_includes path_set, "about/index.html"
  end

  test "allows constructing a Conflict with just a message" do
    error = ZipKit::PathSet::DirectoryClobbersFile.new("Something is off")
    assert_kind_of ZipKit::PathSet::Conflict, error
    assert_equal "Something is off", error.message
    assert_nil error.path
    assert_nil error.conflicting_path
  end

  describe "#include?" do
    test "answers both for specifically added items and for their path components" do
      path_set.add_file_path("dir1/dir2/file.doc")
      path_set.add_directory_path("another-dir/")

      assert_includes path_set, "dir1"
      assert_includes path_set, "dir1/dir2"
      assert_includes path_set, "dir1/dir2/file.doc"
      assert_includes path_set, "another-dir"

      refute_includes path_set, "dir2" # This is only included with its parent
      refute_includes path_set, "not-there" # Just not in this set
    end
  end

  describe "#clear" do
    test "deletes elements" do
      path_set.add_file_path("f")
      path_set.add_directory_path("d")

      assert_includes path_set, "d"
      assert_includes path_set, "f"

      path_set.clear

      refute_includes path_set, "d"
      refute_includes path_set, "f"
    end
  end
end
