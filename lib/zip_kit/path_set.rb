# frozen_string_literal: true

# A ZIP archive contains a flat list of entries. These entries can implicitly
# create directories when the archive is expanded. For example, an entry with
# the filename of "some folder/file.docx" will make the unarchiving application
# create a directory called "some folder" automatically, and then deposit the
# file "file.docx" in that directory. These "implicit" directories can be
# arbitrarily nested, and create a tree structure of directories. That structure
# however is implicit as the archive contains a flat list.
#
# This creates opportunities for conflicts. For example, imagine the following
# structure:
#
# * `something/` - specifies an empty directory with the name "something"
# * `something` - specifies a file, creates a conflict
#
# This can be prevented with filename uniqueness checks. It does get funkier however
# as the rabbit hole goes down:
#
# * `dir/subdir/another_subdir/yet_another_subdir/file.bin` - declares a file and directories
# * `dir/subdir/another_subdir/yet_another_subdir` - declares a file at one of the levels, creates a conflict
#
# The results of this ZIP structure aren't very easy to predict as they depend on the
# application that opens the archive. For example, BOMArchiveHelper on macOS will expand files
# as they are declared in the ZIP, but once a conflict occurs it will fail with "error -21". It
# is not very transparent to the user why unarchiving fails, and it has to - and can reliably - only
# be prevented when the archive gets created.
#
# Unfortunately that conflicts with another "magical" feature of ZipKit which automatically
# "fixes" duplicate filenames - filenames (paths) which have already been added to the archive.
# This fix is performed by appending (1), then (2) and so forth to the filename so that the
# conflict is avoided. This is not possible to apply to directories, because when one of the
# path components is reused in multiple filenames it means those entities should end up in
# the same directory (subdirectory) once the archive is opened.
#
# The `PathSet` keeps track of entries as they get added using 2 Sets (cheap presence checks),
# one for directories and one for files. It will raise a `Conflict` exception if there are
# files clobbering one another, or in case files collide with directories.
class ZipKit::PathSet
  # Raised when a path cannot be added because it collides with a path already in the set
  class Conflict < StandardError
    # @return [String, nil] the path which was being added
    attr_reader :path

    # @return [String, nil] the path already in the set which `path` collides with. It is the
    #   same as `path` when the very same path is already taken, and is one of the ancestors of
    #   `path` when one of the directories `path` would get placed in is already a file
    attr_reader :conflicting_path

    # @param message[String, nil] the error message
    # @param path[String, nil] the path which was being added
    # @param conflicting_path[String, nil] the path already in the set which `path` collides with
    def initialize(message = nil, path: nil, conflicting_path: nil)
      @path = path
      @conflicting_path = conflicting_path
      super(message)
    end
  end

  # Raised when a file is added at a path which is already a directory
  class FileClobbersDirectory < Conflict
  end

  # Raised when a directory is needed at a path which is already a file
  class DirectoryClobbersFile < Conflict
  end

  def initialize
    @known_directories = Set.new
    @known_files = Set.new
    @folded_paths = Set.new
  end

  # Adds a directory path to the set of known paths, including
  # all the directories that contain it. So, calling
  #    add_directory_path("dir/dir2/dir3")
  # will add "dir", "dir/dir2", "dir/dir2/dir3".
  #
  # @param path[String] the path to the directory to add
  # @raise [DirectoryClobbersFile] if the directory or one of its ancestors is already a file
  # @return [void]
  def add_directory_path(path)
    add_directory_and_ancestors(path, added_path: path)
  end

  # Adds a file path to the set of known paths, including
  # all the directories that contain it. Once a file has been added,
  # it is no longer possible to add a directory having the same path
  # as this would cause conflict.
  #
  # The operation also adds all the containing directories for the file, so
  #    add_file_path("dir/dir2/file.doc")
  # will add "dir" and "dir/dir2" as directories, "dir/dir2/dir3".
  #
  # @param file_path[String] the path to the file to add
  # @raise [Conflict] if the same file has already been added
  # @raise [FileClobbersDirectory] if the path is already a directory
  # @raise [DirectoryClobbersFile] if one of the directories the file is in is already a file
  # @return [void]
  def add_file_path(file_path)
    if @known_files.include?(file_path)
      message = "#{file_path.inspect} is already a file in the archive, so it cannot be added again"
      raise Conflict.new(message, path: file_path, conflicting_path: file_path)
    end

    if @known_directories.include?(file_path)
      message = "#{file_path.inspect} is already a directory in the archive, so it cannot be added as a file"
      raise FileClobbersDirectory.new(message, path: file_path, conflicting_path: file_path)
    end

    # Add all the directories which this file is contained in
    *dir_components, _file_name = non_empty_path_components(file_path)
    add_directory_and_ancestors(dir_components.join("/"), added_path: file_path)

    # ...and then the file itself
    @known_files << file_path
    @folded_paths << fold(file_path)
  end

  # Tells whether a specific full path is already known to the PathSet.
  # Can be a path for a directory or for a file.
  #
  # @param path_in_archive[String] the path to check for inclusion
  # @return [Boolean]
  def include?(path_in_archive)
    @known_files.include?(path_in_archive) || @known_directories.include?(path_in_archive)
  end

  # Tells whether adding the path would clobber a known one on macOS and Windows, where `Readme` and `README`
  # are the same file. Different Unicode normalizations of a path are treated as the same too.
  #
  # @param path_in_archive[String] the path to check for inclusion
  # @return [Boolean]
  def include_ignoring_case?(path_in_archive)
    @folded_paths.include?(fold(path_in_archive))
  end

  # Clears the contained sets
  # @return [void]
  def clear
    @known_files.clear
    @known_directories.clear
    @folded_paths.clear
  end

  # Adds the directory or file path to the path set
  #
  # @return [void]
  def add_directory_or_file_path(path_in_archive)
    if path_in_archive.end_with?("/")
      add_directory_path(path_in_archive)
    else
      add_file_path(path_in_archive)
    end
  end

  private

  def add_directory_and_ancestors(directory_path, added_path:)
    path_and_ancestors(directory_path).each do |parent_directory_path|
      if @known_files.include?(parent_directory_path)
        message = if parent_directory_path == non_empty_path_components(added_path).join("/")
          "#{parent_directory_path.inspect} is already a file in the archive, so it cannot be added as a directory"
        else
          "#{parent_directory_path.inspect} is already a file in the archive, so #{added_path.inspect} cannot be placed inside it"
        end
        raise DirectoryClobbersFile.new(message, path: added_path, conflicting_path: parent_directory_path)
      end
      @folded_paths << fold(parent_directory_path) if @known_directories.add?(parent_directory_path)
    end
  end

  def fold(path)
    return path.downcase if path.ascii_only?
    utf8_path = path.dup.force_encoding(Encoding::UTF_8)
    # There is no telling what the letters are if it is not UTF-8
    return path.b unless utf8_path.valid_encoding?
    # Turns "e" with an accent into "é". `unicode_normalize` covers a few more characters, but it
    # does not work in Ractors, see https://bugs.ruby-lang.org/issues/22293
    utf8_path.encode(Encoding::UTF_8, Encoding::UTF8_MAC).downcase(:fold)
  end

  def non_empty_path_components(path)
    path.split("/").reject(&:empty?)
  end

  def path_and_ancestors(path)
    path_components = non_empty_path_components(path)
    path_components.each_with_object([]) do |component, seen|
      seen << [seen.last, component].compact.join("/")
    end
  end
end
