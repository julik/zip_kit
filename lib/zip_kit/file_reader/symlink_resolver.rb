# frozen_string_literal: true

# Finds out where the symlinks in an archive lead, and raises if one leads anywhere but to a file or directory
# which is in the same archive:
#
#     entries = FileReader.read_zip_structure(io: f)
#     symlinks = FileReader::SymlinkResolver.new(entries: entries, io: f)
#     entries.select(&:symlink?).each do |entry|
#       symlinks.realpath(entry) #=> "Versions/A/Resources"
#     end
#
# A symlink can't be judged by its own target. If "a" is a link to "." then "a/../f" looks like it is the same as "f",
# but the OS follows "a" first and ends up outside of the directory the archive has been unpacked to. So we need all
# the entries of the archive, and do the same as the OS does.
#
# The result holds for the archive as a whole. If you create symlinks when unpacking, do it into an empty directory and
# create them after you have written all of the files - so that nothing gets written through them.
class ZipKit::FileReader::SymlinkResolver
  # Same as PATH_MAX and the maximum number of symlinks to follow on Linux
  MAX_PATH_SIZE = 4096
  MAX_LINKS_TO_FOLLOW = 40

  Resolved = Struct.new(:path, :num_links)

  private_constant :MAX_PATH_SIZE, :MAX_LINKS_TO_FOLLOW, :Resolved

  # @param entries[Array<ZipKit::FileReader::ZipEntry>] all the entries of the archive. Their local headers must have been read
  # @param io[#seek, #read] the IO the entries have been read from
  def initialize(entries:, io:)
    @io = io
    @entries_by_path = {}
    entries.each { |e| @entries_by_path[path_of(e)] = e }
    @sorted_paths = @entries_by_path.keys.sort
    @resolved = {}
  end

  # Returns the path the symlink leads to once all the symlinks on the way there have been followed. It is the
  # path of a file or a directory in the archive - a directory gets returned without the trailing slash, and
  # is not guaranteed to have its own entry. The root of the archive is ".".
  #
  # @param entry[ZipKit::FileReader::ZipEntry] a symlink, one of the entries given to the constructor
  # @raise [ZipKit::FileReader::UnsafeSymlink] if the symlink does not lead to something inside of the archive
  # @return [String] the path relative to the root of the archive, in binary encoding like {ZipEntry#filename}
  def realpath(entry)
    raise ArgumentError, "The entry #{quote(entry.filename)} is not a symlink" unless entry.symlink?
    path = resolve(entry, entry, 0).path
    path.empty? ? "." : path.dup
  end

  private

  # @param requested_entry the symlink the caller has asked about, `entry` can be another one which is on the way
  def resolve(entry, requested_entry, depth)
    @resolved[entry] ||= begin
      # Also stops us if the symlinks go in circles
      unsafe!(requested_entry, "leads through more than #{MAX_LINKS_TO_FOLLOW} other symlinks, or in circles") if depth > MAX_LINKS_TO_FOLLOW
      link_path = path_of(entry)
      unsafe!(requested_entry, "has a path longer than #{MAX_PATH_SIZE} bytes") if link_path.bytesize > MAX_PATH_SIZE

      follow(File.join(File.dirname(link_path), read_target(entry, requested_entry)), requested_entry, depth)
    end
  end

  def follow(path, requested_entry, depth)
    current = "".b
    num_links = 1
    path += "." if path.end_with?("/") # Only valid for a directory, same as "/."
    components = path.split("/").reject(&:empty?)
    components.each_with_index do |component, i|
      next if component == "."
      if component == ".."
        unsafe!(requested_entry, "leads outside of the archive") if current.empty?
        current = parent_of(current)
        next
      end

      current = current.empty? ? component : "#{current}/#{component}"
      unsafe!(requested_entry, "leads to a path longer than #{MAX_PATH_SIZE} bytes") if current.bytesize > MAX_PATH_SIZE

      found = @entries_by_path[current]
      if found&.symlink?
        resolved = resolve(found, requested_entry, depth + 1)
        num_links += resolved.num_links
        unsafe!(requested_entry, "leads through more than #{MAX_LINKS_TO_FOLLOW} other symlinks, or in circles") if num_links > MAX_LINKS_TO_FOLLOW
        current = resolved.path
        found = @entries_by_path[current]
      end

      next if directory_at?(current)
      unsafe!(requested_entry, "leads to #{quote(current)}, which is not in the archive") unless found
      unsafe!(requested_entry, "leads through #{quote(current)}, which is not a directory") if i < components.length - 1
    end
    Resolved.new(current, num_links)
  end

  def read_target(entry, requested_entry)
    unsafe!(requested_entry, "leads to a path longer than #{MAX_PATH_SIZE} bytes") if entry.uncompressed_size > MAX_PATH_SIZE

    target = entry.symlink_target_from(@io)
    unsafe!(requested_entry, "has an empty target") if target.empty?
    unsafe!(requested_entry, "leads to the absolute path #{quote(target)}") if target.match?(%r{\A(?:[/\\]|[A-Za-z]:)}n)
    # Would be a path separator on Windows
    unsafe!(requested_entry, "has a backslash in its target #{quote(target)}") if target.include?("\\")
    unsafe!(requested_entry, "has control characters in its target #{quote(target)}") if target.match?(/[\x00-\x1F\x7F]/n)
    target
  end

  # Directories do not need to have an entry. Storing all the ancestors of every path would be
  # quadratic for "a/a/a/a/...", but in a sorted list whatever is inside of the directory comes right after it.
  def directory_at?(path)
    return true if path.empty?
    prefix = path + "/"
    return true if @entries_by_path[path]&.directory?
    following = @sorted_paths.bsearch { |p| p >= prefix }
    !following.nil? && following.start_with?(prefix)
  end

  def parent_of(path)
    separator_at = path.rindex("/")
    separator_at ? path.byteslice(0, separator_at) : "".b
  end

  def path_of(entry)
    entry.filename.b.chomp("/")
  end

  def quote(path)
    return path.b.inspect if path.bytesize <= 128
    "#{path.b.byteslice(0, 128).inspect}... (#{path.bytesize} bytes)"
  end

  def unsafe!(entry, problem)
    raise ZipKit::FileReader::UnsafeSymlink.new("The symlink #{quote(entry.filename)} #{problem}. Symlinks which do not lead to a file or directory " \
      "in the same archive are used to overwrite files outside of the directory the archive gets unpacked to, or to get " \
      "access to private files on the machine which unpacks it.", entry: entry)
  end
end
