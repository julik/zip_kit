# typed: strong
module ZipKit
  VERSION = T.let(T.unsafe(nil), String)

  # Converts Strings to the Unicode normalization form D, with all characters taken apart as far as possible. The result is
  # the same as with `unicode_normalize(:nfd)`, but that one only works in the main Ractor since it has a global cache - see
  # https://bugs.ruby-lang.org/issues/22293 - and takes quadratic time if there are lots of combining characters in a row
  module NFD
    HANGUL_SYLLABLES = T.let(0xAC00..0xD7A3, T.untyped)

    # _@param_ `string` — a valid UTF-8 String
    sig { params(string: String).returns(String) }
    def self.call(string); end

    # sord omit - no YARD type given for "character", using untyped
    # sord omit - no YARD return type given, using untyped
    # The syllables are not in the table since they can be computed, see https://www.unicode.org/versions/latest/core-spec/chapter-3/#G56669
    sig { params(character: T.untyped).returns(T.untyped) }
    def self.decompose_hangul(character); end
  end

  class Railtie < Rails::Railtie
  end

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
  class PathSet
    sig { void }
    def initialize; end

    # Adds a directory path to the set of known paths, including
    # all the directories that contain it. So, calling
    #    add_directory_path("dir/dir2/dir3")
    # will add "dir", "dir/dir2", "dir/dir2/dir3".
    # 
    # _@param_ `path` — the path to the directory to add
    sig { params(path: String).void }
    def add_directory_path(path); end

    # Adds a file path to the set of known paths, including
    # all the directories that contain it. Once a file has been added,
    # it is no longer possible to add a directory having the same path
    # as this would cause conflict.
    # 
    # The operation also adds all the containing directories for the file, so
    #    add_file_path("dir/dir2/file.doc")
    # will add "dir" and "dir/dir2" as directories, "dir/dir2/dir3".
    # 
    # _@param_ `file_path` — the path to the file to add
    sig { params(file_path: String).void }
    def add_file_path(file_path); end

    # Tells whether a specific full path is already known to the PathSet.
    # Can be a path for a directory or for a file.
    # 
    # _@param_ `path_in_archive` — the path to check for inclusion
    sig { params(path_in_archive: String).returns(T::Boolean) }
    def include?(path_in_archive); end

    # Tells whether adding the path would clobber a known one on macOS and Windows, where `Readme` and `README`
    # are the same file. Different Unicode normalizations of a path are treated as the same too.
    # 
    # _@param_ `path_in_archive` — the path to check for inclusion
    sig { params(path_in_archive: String).returns(T::Boolean) }
    def include_ignoring_case?(path_in_archive); end

    # Clears the contained sets
    sig { void }
    def clear; end

    # sord omit - no YARD type given for "path_in_archive", using untyped
    # Adds the directory or file path to the path set
    sig { params(path_in_archive: T.untyped).void }
    def add_directory_or_file_path(path_in_archive); end

    # sord omit - no YARD type given for "directory_path", using untyped
    # sord omit - no YARD type given for "added_path:", using untyped
    # sord omit - no YARD return type given, using untyped
    sig { params(directory_path: T.untyped, added_path: T.untyped).returns(T.untyped) }
    def add_directory_and_ancestors(directory_path, added_path:); end

    # sord omit - no YARD type given for "path", using untyped
    # sord omit - no YARD return type given, using untyped
    sig { params(path: T.untyped).returns(T.untyped) }
    def fold(path); end

    # sord omit - no YARD type given for "path", using untyped
    # sord omit - no YARD return type given, using untyped
    sig { params(path: T.untyped).returns(T.untyped) }
    def non_empty_path_components(path); end

    # sord omit - no YARD type given for "path", using untyped
    # sord omit - no YARD return type given, using untyped
    sig { params(path: T.untyped).returns(T.untyped) }
    def path_and_ancestors(path); end

    # Raised when a path cannot be added because it collides with a path already in the set
    class Conflict < StandardError
      # _@param_ `message` — the error message
      # 
      # _@param_ `path` — the path which was being added
      # 
      # _@param_ `conflicting_path` — the path already in the set which `path` collides with
      sig { params(message: T.nilable(String), path: T.nilable(String), conflicting_path: T.nilable(String)).void }
      def initialize(message = nil, path: nil, conflicting_path: nil); end

      # _@return_ — the path which was being added
      sig { returns(T.nilable(String)) }
      attr_reader :path

      # _@return_ — the path already in the set which `path` collides with. It is the
      # same as `path` when the very same path is already taken, and is one of the ancestors of
      # `path` when one of the directories `path` would get placed in is already a file
      sig { returns(T.nilable(String)) }
      attr_reader :conflicting_path
    end

    # Raised when a file is added at a path which is already a directory
    class FileClobbersDirectory < ZipKit::PathSet::Conflict
    end

    # Raised when a directory is needed at a path which is already a file
    class DirectoryClobbersFile < ZipKit::PathSet::Conflict
    end
  end

  # Is used to write ZIP archives without having to read them back or to overwrite
  # data. It outputs into any object that supports `<<` or `write`, namely:
  # 
  # * `Array` - will contain binary strings
  # * `File` - data will be written to it as it gets generated
  # * `IO` (`Socket`, `StringIO`) - data gets written into it
  # * `String` - in binary encoding and unfrozen - also makes a decent output target
  # 
  # or anything else that responds to `#<<` or `#write`.
  # 
  # You can also combine output through the `Streamer` with direct output to the destination,
  # all while preserving the correct offsets in the ZIP file structures. This allows usage
  # of `sendfile()` or socket `splice()` calls for "through" proxying.
  # 
  # If you want to avoid data descriptors - or write data bypassing the Streamer -
  # you need to know the CRC32 (as a uint) and the filesize upfront,
  # before the writing of the entry body starts.
  # 
  # ## Using the Streamer with runtime compression
  # 
  # You can use the Streamer with data descriptors (the CRC32 and the sizes will be
  # written after the file data). This allows non-rewinding on-the-fly compression.
  # The streamer will pick the optimum compression method ("stored" or "deflated")
  # depending on the nature of the byte stream you send into it (by using a small buffer).
  # If you are compressing large files, the Deflater object that the Streamer controls
  # will be regularly flushed to prevent memory inflation.
  # 
  #     ZipKit::Streamer.open(file_socket_or_string) do |zip|
  #       zip.write_file('mov.mp4') do |sink|
  #         File.open('mov.mp4', 'rb'){|source| IO.copy_stream(source, sink) }
  #       end
  #       zip.write_file('long-novel.txt') do |sink|
  #         File.open('novel.txt', 'rb'){|source| IO.copy_stream(source, sink) }
  #       end
  #     end
  # 
  # The central directory will be written automatically at the end of the `open` block.
  # 
  # ## Using the Streamer with entries of known size and having a known CRC32 checksum
  # 
  # Streamer allows "IO splicing" - in this mode it will only control the metadata output,
  # but you can write the data to the socket/file outside of the Streamer. For example, when
  # using the sendfile gem:
  # 
  #     ZipKit::Streamer.open(socket) do | zip |
  #       zip.add_stored_entry(filename: "myfile1.bin", size: 9090821, crc32: 12485)
  #       socket.sendfile(tempfile1)
  #       zip.simulate_write(tempfile1.size)
  # 
  #       zip.add_stored_entry(filename: "myfile2.bin", size: 458678, crc32: 89568)
  #       socket.sendfile(tempfile2)
  #       zip.simulate_write(tempfile2.size)
  #     end
  # 
  # Note that you need to use `simulate_write` in this case. This needs to happen since Streamer
  # writes absolute offsets into the ZIP (local file header offsets and the like),
  # and it relies on the output object to tell it how many bytes have been written
  # so far. When using `sendfile` the Ruby write methods get bypassed entirely, and the
  # offsets in the IO will not be updated - which will result in an invalid ZIP.
  # 
  # 
  # ## On-the-fly deflate -using the Streamer with async/suspended writes and data descriptors
  # 
  # If you are unable to use the block versions of `write_deflated_file` and `write_stored_file`
  # there is an option to use a separate writer object. It gets returned from `write_deflated_file`
  # and `write_stored_file` if you do not provide them with a block, and will accept data writes.
  # Do note that you _must_ call `#close` on that object yourself:
  # 
  #     ZipKit::Streamer.open(socket) do | zip |
  #       w = zip.write_stored_file('mov.mp4')
  #       IO.copy_stream(source_io, w)
  #       w.close
  #     end
  # 
  # The central directory will be written automatically at the end of the `open` block. If you need
  # to manage the Streamer manually, or defer the central directory write until appropriate, use
  # the constructor instead and call `Streamer#close`:
  # 
  #     zip = ZipKit::Streamer.new(out_io)
  #     .....
  #     zip.close
  # 
  # Calling {Streamer#close} **will not** call `#close` on the underlying IO object.
  # 
  # ## Writing EPUB and OpenDocument containers
  # 
  # EPUB (via its Open Container Format, OCF) and OpenDocument are ZIP files with an extra rule: the
  # first entry must be a file called `mimetype`, stored without compression and with no extra fields
  # in its local header. Readers check this by looking at the raw bytes at fixed offsets: the media type
  # must start at byte 38 of the file. Pass `ocf: true` and write the `mimetype` file first:
  # 
  #     ZipKit::Streamer.open(epub_file, ocf: true) do |zip|
  #       zip.write_mimetype_file("application/epub+zip")
  #       zip.write_file("META-INF/container.xml") { |sink| sink << container_xml }
  #       ...
  #     end
  # 
  # With `ocf: true` the Streamer will raise {OCFViolation} if the first entry it is asked to write
  # would make the archive non-conformant, or if a file name is not allowed in such a container.
  class Streamer
    include ZipKit::WriteShovel
    STORED = T.let(0, T.untyped)
    DEFLATED = T.let(8, T.untyped)
    EntryBodySizeMismatch = T.let(Class.new(StandardError), T.untyped)
    OCFViolation = T.let(Class.new(StandardError), T.untyped)
    InvalidOutput = T.let(Class.new(ArgumentError), T.untyped)
    Overflow = T.let(Class.new(StandardError), T.untyped)
    UnknownMode = T.let(Class.new(StandardError), T.untyped)
    OffsetOutOfSync = T.let(Class.new(StandardError), T.untyped)
    OCF_FORBIDDEN_CHARACTERS = T.let(begin
  ranges = [0x22, 0x2A, 0x3A, 0x3C, 0x3E, 0x3F, 0x5C, 0x7C].map { |c| [c, c] }
  ranges << [0x00, 0x1F] # C0
  ranges << [0x7F, 0x9F] # DEL and C1
  ranges << [0xE000, 0xF8FF] # Private Use Area
  ranges << [0xFDD0, 0xFDEF] # noncharacters
  ranges << [0xFFF0, 0xFFFF] # Specials, includes the U+FFFE and U+FFFF noncharacters
  ranges += (1..14).map { |plane| [plane * 0x10000 + 0xFFFE, plane * 0x10000 + 0xFFFF] } # noncharacters
  ranges << [0xF0000, 0x10FFFF] # Supplementary Private Use Areas
  Regexp.new("[" + ranges.map { |from, to| format("\\u{%X}-\\u{%X}", from, to) }.join + "]").freeze
end, T.untyped)
    OCF_MAX_FILENAME_BYTES = T.let(255, T.untyped)

    # sord omit - no YARD return type given, using untyped
    # Creates a new Streamer on top of the given IO-ish object and yields it. Once the given block
    # returns, the Streamer will have it's `close` method called, which will write out the central
    # directory of the archive to the output.
    # 
    # _@param_ `stream` — the destination IO for the ZIP (should respond to `tell` and `<<`)
    # 
    # _@param_ `kwargs_for_new` — keyword arguments for #initialize
    sig { params(stream: IO, kwargs_for_new: T::Hash[T.untyped, T.untyped]).returns(T.untyped) }
    def self.open(stream, **kwargs_for_new); end

    # sord duck - #<< looks like a duck type, replacing with untyped
    # Creates a new Streamer on top of the given IO-ish object.
    # 
    # _@param_ `writable` — the destination IO for the ZIP. Anything that responds to `<<` can be used.
    # 
    # _@param_ `writer` — the object to be used as the writer. Defaults to an instance of ZipKit::ZipWriter, normally you won't need to override it
    # 
    # _@param_ `auto_rename_duplicate_filenames` — whether duplicate filenames, when encountered, should be suffixed with (1), (2) etc. Filenames which only differ by case or Unicode normalization are duplicates as well, since they overwrite each other on macOS and Windows. Default value is `false` - if duplicate names are used an exception will be raised, but only if they are exactly the same
    # 
    # _@param_ `ocf` — whether the archive must be an OCF container (EPUB) or an OpenDocument package. When set, the first entry must be a stored `mimetype` file without a data descriptor - use {#write_mimetype_file} for it - and {OCFViolation} gets raised otherwise. That entry will be written without the extended timestamp extra field, which those formats forbid. All file names get checked against the OCF rules too: valid UTF-8, no forbidden characters, no names longer than 255 bytes or ending with a ".", and no two names in a directory which only differ by case or Unicode normalization.
    sig do
      params(
        writable: T.untyped,
        writer: ZipKit::ZipWriter,
        auto_rename_duplicate_filenames: T::Boolean,
        ocf: T::Boolean
      ).void
    end
    def initialize(writable, writer: create_writer, auto_rename_duplicate_filenames: false, ocf: false); end

    # Writes a part of a zip entry body (actual binary data of the entry) into the output stream.
    # 
    # _@param_ `binary_data` — a String in binary encoding
    # 
    # _@return_ — self
    sig { params(binary_data: String).returns(T.untyped) }
    def <<(binary_data); end

    # Advances the internal IO pointer to keep the offsets of the ZIP file in
    # check. Use this if you are going to use accelerated writes to the socket
    # (like the `sendfile()` call) after writing the headers, or if you
    # just need to figure out the size of the archive.
    # 
    # _@param_ `num_bytes` — how many bytes are going to be written bypassing the Streamer
    # 
    # _@return_ — position in the output stream / ZIP archive
    sig { params(num_bytes: Integer).returns(Integer) }
    def simulate_write(num_bytes); end

    # Writes out the local header for an entry (file in the ZIP) that is using
    # the deflated storage model (is compressed). Once this method is called,
    # the `<<` method has to be called to write the actual contents of the body.
    # 
    # Note that the deflated body that is going to be written into the output
    # has to be _precompressed_ (pre-deflated) before writing it into the
    # Streamer, because otherwise it is impossible to know it's size upfront.
    # 
    # _@param_ `filename` — the name of the file in the entry
    # 
    # _@param_ `modification_time` — the modification time of the file in the archive
    # 
    # _@param_ `compressed_size` — the size of the compressed entry that is going to be written into the archive
    # 
    # _@param_ `uncompressed_size` — the size of the entry when uncompressed, in bytes
    # 
    # _@param_ `crc32` — the CRC32 checksum of the entry when uncompressed
    # 
    # _@param_ `use_data_descriptor` — whether the entry body will be followed by a data descriptor
    # 
    # _@param_ `unix_permissions` — which UNIX permissions to set, normally the default should be used
    # 
    # _@return_ — the offset the output IO is at after writing the entry header
    sig do
      params(
        filename: String,
        modification_time: Time,
        compressed_size: Integer,
        uncompressed_size: Integer,
        crc32: Integer,
        unix_permissions: T.nilable(Integer),
        use_data_descriptor: T::Boolean
      ).returns(Integer)
    end
    def add_deflated_entry(filename:, modification_time: Time.now.utc, compressed_size: 0, uncompressed_size: 0, crc32: 0, unix_permissions: nil, use_data_descriptor: false); end

    # Writes out the local header for an entry (file in the ZIP) that is using
    # the stored storage model (is stored as-is).
    # Once this method is called, the `<<` method has to be called one or more
    # times to write the actual contents of the body.
    # 
    # _@param_ `filename` — the name of the file in the entry
    # 
    # _@param_ `modification_time` — the modification time of the file in the archive
    # 
    # _@param_ `size` — the size of the file when uncompressed, in bytes
    # 
    # _@param_ `crc32` — the CRC32 checksum of the entry when uncompressed
    # 
    # _@param_ `use_data_descriptor` — whether the entry body will be followed by a data descriptor. When in use
    # 
    # _@param_ `unix_permissions` — which UNIX permissions to set, normally the default should be used
    # 
    # _@return_ — the offset the output IO is at after writing the entry header
    sig do
      params(
        filename: String,
        modification_time: Time,
        size: Integer,
        crc32: Integer,
        unix_permissions: T.nilable(Integer),
        use_data_descriptor: T::Boolean
      ).returns(Integer)
    end
    def add_stored_entry(filename:, modification_time: Time.now.utc, size: 0, crc32: 0, unix_permissions: nil, use_data_descriptor: false); end

    # Writes the `mimetype` file which EPUB (OCF) and OpenDocument containers have to start with.
    # The entry is stored, has no data descriptor and no extra fields, so that the media type
    # ends up at byte 38 of the archive if this is the first entry.
    # 
    # _@param_ `media_type` — the media type, like "application/epub+zip"
    # 
    # _@param_ `modification_time` — the modification time of the file in the archive
    # 
    # _@return_ — the offset the output IO is at after writing the entry
    sig { params(media_type: String, modification_time: Time).returns(Integer) }
    def write_mimetype_file(media_type, modification_time: Time.now.utc); end

    # Adds an empty directory to the archive with a size of 0 and permissions of 755.
    # 
    # _@param_ `dirname` — the name of the directory in the archive
    # 
    # _@param_ `modification_time` — the modification time of the directory in the archive
    # 
    # _@param_ `unix_permissions` — which UNIX permissions to set, normally the default should be used
    # 
    # _@return_ — the offset the output IO is at after writing the entry header
    sig { params(dirname: String, modification_time: Time, unix_permissions: T.nilable(Integer)).returns(Integer) }
    def add_empty_directory(dirname:, modification_time: Time.now.utc, unix_permissions: nil); end

    # Opens the stream for a file stored in the archive, and yields a writer
    # for that file to the block.
    # The writer will buffer a small amount of data and see whether compression is
    # effective for the data being output. If compression turns out to work well -
    # for instance, if the output is mostly text - it is going to create a deflated
    # file inside the zip. If the compression benefits are negligible, it will
    # create a stored file inside the zip. It will delegate either to `write_deflated_file`
    # or to `write_stored_file`.
    # 
    # Using a block, the write will be terminated with a data descriptor outright.
    # 
    #     zip.write_file("foo.txt") do |sink|
    #       IO.copy_stream(source_file, sink)
    #     end
    # 
    # If deferred writes are desired (for example - to integrate with an API that
    # does not support blocks, or to work with non-blocking environments) the method
    # has to be called without a block. In that case it returns the sink instead,
    # permitting to write to it in a deferred fashion. When `close` is called on
    # the sink, any remanining compression output will be flushed and the data
    # descriptor is going to be written.
    # 
    # Note that even though it does not have to happen within the same call stack,
    # call sequencing still must be observed. It is therefore not possible to do
    # this:
    # 
    #     writer_for_file1 = zip.write_file("somefile.jpg")
    #     writer_for_file2 = zip.write_file("another.tif")
    #     writer_for_file1 << data
    #     writer_for_file2 << data
    # 
    # because it is likely to result in an invalid ZIP file structure later on.
    # So using this facility in async scenarios is certainly possible, but care
    # and attention is recommended.
    # 
    # _@param_ `filename` — the name of the file in the archive
    # 
    # _@param_ `modification_time` — the modification time of the file in the archive
    # 
    # _@param_ `unix_permissions` — which UNIX permissions to set, normally the default should be used
    # 
    # _@return_ — without a block - the Writable sink which has to be closed manually
    sig do
      params(
        filename: String,
        modification_time: Time,
        unix_permissions: T.nilable(Integer),
        blk: T.proc.params(sink: ZipKit::Streamer::Writable).void
      ).returns(ZipKit::Streamer::Writable)
    end
    def write_file(filename, modification_time: Time.now.utc, unix_permissions: nil, &blk); end

    # Opens the stream for a stored file in the archive, and yields a writer
    # for that file to the block.
    # Once the write completes, a data descriptor will be written with the
    # actual compressed/uncompressed sizes and the CRC32 checksum.
    # 
    # Using a block, the write will be terminated with a data descriptor outright.
    # 
    #     zip.write_stored_file("foo.txt") do |sink|
    #       IO.copy_stream(source_file, sink)
    #     end
    # 
    # If deferred writes are desired (for example - to integrate with an API that
    # does not support blocks, or to work with non-blocking environments) the method
    # has to be called without a block. In that case it returns the sink instead,
    # permitting to write to it in a deferred fashion. When `close` is called on
    # the sink, any remanining compression output will be flushed and the data
    # descriptor is going to be written.
    # 
    # Note that even though it does not have to happen within the same call stack,
    # call sequencing still must be observed. It is therefore not possible to do
    # this:
    # 
    #     writer_for_file1 = zip.write_stored_file("somefile.jpg")
    #     writer_for_file2 = zip.write_stored_file("another.tif")
    #     writer_for_file1 << data
    #     writer_for_file2 << data
    # 
    # because it is likely to result in an invalid ZIP file structure later on.
    # So using this facility in async scenarios is certainly possible, but care
    # and attention is recommended.
    # 
    # If an exception is raised inside the block that is passed to the method, a `rollback!` call
    # will be performed automatically and the entry just written will be omitted from the ZIP
    # central directory. This can be useful if you want to rescue the exception and reattempt
    # adding the ZIP file. Note that you will need to call `write_deflated_file` again to start a
    # new file - you can't keep writing to the one that failed.
    # 
    # _@param_ `filename` — the name of the file in the archive
    # 
    # _@param_ `modification_time` — the modification time of the file in the archive
    # 
    # _@param_ `unix_permissions` — which UNIX permissions to set, normally the default should be used
    # 
    # _@return_ — without a block - the Writable sink which has to be closed manually
    sig do
      params(
        filename: String,
        modification_time: Time,
        unix_permissions: T.nilable(Integer),
        blk: T.proc.params(sink: ZipKit::Streamer::Writable).void
      ).returns(ZipKit::Streamer::Writable)
    end
    def write_stored_file(filename, modification_time: Time.now.utc, unix_permissions: nil, &blk); end

    # Opens the stream for a deflated file in the archive, and yields a writer
    # for that file to the block. Once the write completes, a data descriptor
    # will be written with the actual compressed/uncompressed sizes and the
    # CRC32 checksum.
    # 
    # Using a block, the write will be terminated with a data descriptor outright.
    # 
    #     zip.write_stored_file("foo.txt") do |sink|
    #       IO.copy_stream(source_file, sink)
    #     end
    # 
    # If deferred writes are desired (for example - to integrate with an API that
    # does not support blocks, or to work with non-blocking environments) the method
    # has to be called without a block. In that case it returns the sink instead,
    # permitting to write to it in a deferred fashion. When `close` is called on
    # the sink, any remanining compression output will be flushed and the data
    # descriptor is going to be written.
    # 
    # Note that even though it does not have to happen within the same call stack,
    # call sequencing still must be observed. It is therefore not possible to do
    # this:
    # 
    #     writer_for_file1 = zip.write_deflated_file("somefile.jpg")
    #     writer_for_file2 = zip.write_deflated_file("another.tif")
    #     writer_for_file1 << data
    #     writer_for_file2 << data
    #     writer_for_file1.close
    #     writer_for_file2.close
    # 
    # because it is likely to result in an invalid ZIP file structure later on.
    # So using this facility in async scenarios is certainly possible, but care
    # and attention is recommended.
    # 
    # If an exception is raised inside the block that is passed to the method, a `rollback!` call
    # will be performed automatically and the entry just written will be omitted from the ZIP
    # central directory. This can be useful if you want to rescue the exception and reattempt
    # adding the ZIP file. Note that you will need to call `write_deflated_file` again to start a
    # new file - you can't keep writing to the one that failed.
    # 
    # _@param_ `filename` — the name of the file in the archive
    # 
    # _@param_ `modification_time` — the modification time of the file in the archive
    # 
    # _@param_ `unix_permissions` — which UNIX permissions to set, normally the default should be used
    # 
    # _@return_ — without a block - the Writable sink which has to be closed manually
    sig do
      params(
        filename: String,
        modification_time: Time,
        unix_permissions: T.nilable(Integer),
        blk: T.proc.params(sink: ZipKit::Streamer::Writable).void
      ).returns(ZipKit::Streamer::Writable)
    end
    def write_deflated_file(filename, modification_time: Time.now.utc, unix_permissions: nil, &blk); end

    # Closes the archive. Writes the central directory, and switches the writer into
    # a state where it can no longer be written to.
    # 
    # Once this method is called, the `Streamer` should be discarded (the ZIP archive is complete).
    # 
    # _@return_ — the offset the output IO is at after closing the archive
    sig { returns(Integer) }
    def close; end

    # Sets up the ZipWriter with wrappers if necessary. The method is called once, when the Streamer
    # gets instantiated - the Writer then gets reused. This method is primarily there so that you
    # can override it.
    # 
    # _@return_ — the writer to perform writes with
    sig { returns(ZipKit::ZipWriter) }
    def create_writer; end

    # Updates the last entry written with the CRC32 checksum and compressed/uncompressed
    # sizes. For stored entries, `compressed_size` and `uncompressed_size` are the same.
    # After updating the entry will immediately write the data descriptor bytes
    # to the output.
    # 
    # _@param_ `crc32` — the CRC32 checksum of the entry when uncompressed
    # 
    # _@param_ `compressed_size` — the size of the compressed segment within the ZIP
    # 
    # _@param_ `uncompressed_size` — the size of the entry once uncompressed
    # 
    # _@return_ — the offset the output IO is at after writing the data descriptor
    sig { params(crc32: Integer, compressed_size: Integer, uncompressed_size: Integer).returns(Integer) }
    def update_last_entry_and_write_data_descriptor(crc32:, compressed_size:, uncompressed_size:); end

    # Removes the buffered local entry for the last file written. This can be used when rescuing from exceptions
    # when you want to skip the file that failed writing into the ZIP from getting written out into the
    # ZIP central directory. This is useful when, for example, you encounter errors retrieving the file
    # that you want to place inside the ZIP from a remote storage location and some network exception
    # gets raised. `write_deflated_file` and `write_stored_file` will rollback for you automatically.
    # Of course it is not possible to remove the failed entry from the ZIP file entirely, as the data
    # is likely already on the wire. However, excluding the entry from the central directory of the ZIP
    # file will allow better-behaved ZIP unarchivers to extract the entries which did store correctly,
    # provided they read the ZIP from the central directory and not straight-ahead.
    # Rolling back does not perform any writes.
    # 
    # `rollback!` gets called for you if an exception is raised inside the block of `write_file`,
    # `write_deflated_file` and `write_stored_file`.
    # 
    # _@return_ — position in the output stream / ZIP archive
    # 
    # ```ruby
    # zip.add_stored_entry(filename: "data.bin", size: 4.megabytes, crc32: the_crc)
    # while chunk = remote.read(65*2048)
    #   zip << chunk
    # rescue Timeout::Error
    #   zip.rollback!
    #   # and proceed to the next file
    # end
    # ```
    sig { returns(Integer) }
    def rollback!; end

    # sord omit - no YARD type given for "writable", using untyped
    # sord omit - no YARD return type given, using untyped
    sig { params(writable: T.untyped, block_to_pass_writable_to: T.untyped).returns(T.untyped) }
    def yield_or_return_writable(writable, &block_to_pass_writable_to); end

    # sord omit - no YARD return type given, using untyped
    sig { returns(T.untyped) }
    def verify_offsets!; end

    # sord omit - no YARD type given for "filename:", using untyped
    # sord omit - no YARD type given for "modification_time:", using untyped
    # sord omit - no YARD type given for "crc32:", using untyped
    # sord omit - no YARD type given for "storage_mode:", using untyped
    # sord omit - no YARD type given for "compressed_size:", using untyped
    # sord omit - no YARD type given for "uncompressed_size:", using untyped
    # sord omit - no YARD type given for "use_data_descriptor:", using untyped
    # sord omit - no YARD type given for "unix_permissions:", using untyped
    # sord omit - no YARD type given for "extended_timestamp:", using untyped
    # sord omit - no YARD return type given, using untyped
    sig do
      params(
        filename: T.untyped,
        modification_time: T.untyped,
        crc32: T.untyped,
        storage_mode: T.untyped,
        compressed_size: T.untyped,
        uncompressed_size: T.untyped,
        use_data_descriptor: T.untyped,
        unix_permissions: T.untyped,
        extended_timestamp: T.untyped
      ).returns(T.untyped)
    end
    def add_file_and_write_local_header(filename:, modification_time:, crc32:, storage_mode:, compressed_size:, uncompressed_size:, use_data_descriptor:, unix_permissions:, extended_timestamp: true); end

    # sord omit - no YARD type given for "filename", using untyped
    # sord omit - no YARD type given for "storage_mode", using untyped
    # sord omit - no YARD type given for "use_data_descriptor", using untyped
    # sord omit - no YARD return type given, using untyped
    sig { params(filename: T.untyped, storage_mode: T.untyped, use_data_descriptor: T.untyped).returns(T.untyped) }
    def verify_ocf_mimetype_entry!(filename, storage_mode, use_data_descriptor); end

    # sord omit - no YARD type given for "filename", using untyped
    # sord omit - no YARD return type given, using untyped
    sig { params(filename: T.untyped).returns(T.untyped) }
    def verify_ocf_filename!(filename); end

    # sord omit - no YARD type given for "filename", using untyped
    # sord omit - no YARD return type given, using untyped
    sig { params(filename: T.untyped).returns(T.untyped) }
    def register_ocf_folded_path(filename); end

    # sord omit - no YARD type given for "path", using untyped
    # sord omit - no YARD return type given, using untyped
    # Directories have to be unique too, so "OEBPS/a.xhtml" and "oebps/b.xhtml" clash on "OEBPS"
    sig { params(path: T.untyped).returns(T.untyped) }
    def each_ocf_folded_prefix(path); end

    # sord omit - no YARD type given for "filename", using untyped
    # sord omit - no YARD return type given, using untyped
    sig { params(filename: T.untyped).returns(T.untyped) }
    def remove_backslash(filename); end

    # Writes the given data to the output stream. Allows the object to be used as
    # a target for `IO.copy_stream(from, to)`
    # 
    # _@param_ `bytes` — the binary string to write (part of the uncompressed file)
    # 
    # _@return_ — the number of bytes written (will always be the bytesize of `bytes`)
    sig { params(bytes: String).returns(Integer) }
    def write(bytes); end

    # Is used internally by Streamer to keep track of entries in the archive during writing.
    # Normally you will not have to use this class directly
    class Entry < Struct
      sig { void }
      def initialize; end

      # sord omit - no YARD return type given, using untyped
      sig { returns(T.untyped) }
      def total_bytes_used; end

      # sord omit - no YARD return type given, using untyped
      # Set the general purpose flags for the entry. We care about is the EFS
      # bit (bit 11) which should be set if the filename is UTF8. If it is, we need to set the
      # bit so that the unarchiving application knows that the filename in the archive is UTF-8
      # encoded, and not some DOS default. For ASCII entries it does not matter.
      # Additionally, we care about bit 3 which toggles the use of the postfix data descriptor.
      sig { returns(T.untyped) }
      def gp_flags; end

      sig { returns(T::Boolean) }
      def filler?; end

      # Returns the value of attribute filename
      sig { returns(Object) }
      attr_accessor :filename

      # Returns the value of attribute crc32
      sig { returns(Object) }
      attr_accessor :crc32

      # Returns the value of attribute compressed_size
      sig { returns(Object) }
      attr_accessor :compressed_size

      # Returns the value of attribute uncompressed_size
      sig { returns(Object) }
      attr_accessor :uncompressed_size

      # Returns the value of attribute storage_mode
      sig { returns(Object) }
      attr_accessor :storage_mode

      # Returns the value of attribute mtime
      sig { returns(Object) }
      attr_accessor :mtime

      # Returns the value of attribute use_data_descriptor
      sig { returns(Object) }
      attr_accessor :use_data_descriptor

      # Returns the value of attribute local_header_offset
      sig { returns(Object) }
      attr_accessor :local_header_offset

      # Returns the value of attribute bytes_used_for_local_header
      sig { returns(Object) }
      attr_accessor :bytes_used_for_local_header

      # Returns the value of attribute bytes_used_for_data_descriptor
      sig { returns(Object) }
      attr_accessor :bytes_used_for_data_descriptor

      # Returns the value of attribute unix_permissions
      sig { returns(Object) }
      attr_accessor :unix_permissions

      # Returns the value of attribute extended_timestamp
      sig { returns(Object) }
      attr_accessor :extended_timestamp
    end

    # Is used internally by Streamer to keep track of entries in the archive during writing.
    # Normally you will not have to use this class directly
    class Filler < Struct
      sig { returns(T::Boolean) }
      def filler?; end

      # Returns the value of attribute total_bytes_used
      sig { returns(Object) }
      attr_accessor :total_bytes_used
    end

    # Gets yielded from the writing methods of the Streamer
    # and accepts the data being written into the ZIP for deflate
    # or stored modes. Can be used as a destination for `IO.copy_stream`
    # 
    #    IO.copy_stream(File.open('source.bin', 'rb), writable)
    class Writable
      include ZipKit::WriteShovel

      # sord omit - no YARD type given for "streamer", using untyped
      # sord omit - no YARD type given for "writer", using untyped
      # Initializes a new Writable with the object it delegates the writes to.
      # Normally you would not need to use this method directly
      sig { params(streamer: T.untyped, writer: T.untyped).void }
      def initialize(streamer, writer); end

      # Writes the given data to the output stream
      # 
      # _@param_ `string` — the string to write (part of the uncompressed file)
      sig { params(string: String).returns(T.self_type) }
      def <<(string); end

      # sord omit - no YARD return type given, using untyped
      # Flushes the writer and recovers the CRC32/size values. It then calls
      # `update_last_entry_and_write_data_descriptor` on the given Streamer.
      sig { returns(T.untyped) }
      def close; end

      # sord omit - no YARD return type given, using untyped
      sig { returns(T.untyped) }
      def release_resources_on_failure!; end

      # Writes the given data to the output stream. Allows the object to be used as
      # a target for `IO.copy_stream(from, to)`
      # 
      # _@param_ `bytes` — the binary string to write (part of the uncompressed file)
      # 
      # _@return_ — the number of bytes written (will always be the bytesize of `bytes`)
      sig { params(bytes: String).returns(Integer) }
      def write(bytes); end
    end

    # Will be used to pick whether to store a file in the `stored` or
    # `deflated` mode, by compressing the first N bytes of the file and
    # comparing the stored and deflated data sizes. If deflate produces
    # a sizable compression gain for this data, it will create a deflated
    # file inside the ZIP archive. If the file doesn't compress well, it
    # will use the "stored" mode for the entry. About 128KB of the
    # file will be buffered to pick the appropriate storage mode. The
    # Heuristic will call either `write_stored_file` or `write_deflated_file`
    # on the Streamer passed into it once it knows which compression
    # method should be applied
    class Heuristic < ZipKit::Streamer::Writable
      include ZipKit::ZlibCleanup
      BYTES_WRITTEN_THRESHOLD = T.let(128 * 1024, T.untyped)
      MINIMUM_VIABLE_COMPRESSION = T.let(0.75, T.untyped)

      # sord omit - no YARD type given for "streamer", using untyped
      # sord omit - no YARD type given for "filename", using untyped
      # sord omit - no YARD type given for "**write_file_options", using untyped
      sig { params(streamer: T.untyped, filename: T.untyped, write_file_options: T.untyped).void }
      def initialize(streamer, filename, **write_file_options); end

      # sord infer - argument name in single @param inferred as "bytes"
      sig { params(bytes: String).returns(T.self_type) }
      def <<(bytes); end

      # sord omit - no YARD return type given, using untyped
      sig { returns(T.untyped) }
      def close; end

      # sord omit - no YARD return type given, using untyped
      sig { returns(T.untyped) }
      def release_resources_on_failure!; end

      # sord omit - no YARD return type given, using untyped
      sig { returns(T.untyped) }
      def decide; end

      # sord warn - "Zlib::Deflater?" does not appear to be a type
      # This method is used to flush and close the native zlib handles
      # should an archiving routine encounter an error. This is necessary,
      # since otherwise unclosed deflaters may hang around in memory
      # indefinitely, creating leaks.
      # 
      # _@param_ `deflater` — the deflater to safely finish and close
      # 
      # _@return_ — void
      sig { params(deflater: SORD_ERROR_ZlibDeflater).returns(T.untyped) }
      def safely_dispose_of_incomplete_deflater(deflater); end
    end

    # Sends writes to the given `io`, and also registers all the data passing
    # through it in a CRC32 checksum calculator. Is made to be completely
    # interchangeable with the DeflatedWriter in terms of interface.
    class StoredWriter
      include ZipKit::WriteShovel
      CRC32_BUFFER_SIZE = T.let(64 * 1024, T.untyped)

      # sord omit - no YARD type given for "io", using untyped
      sig { params(io: T.untyped).void }
      def initialize(io); end

      # Writes the given data to the contained IO object.
      # 
      # _@param_ `data` — data to be written
      # 
      # _@return_ — self
      sig { params(data: String).returns(T.untyped) }
      def <<(data); end

      # Returns the amount of data written and the CRC32 checksum. The return value
      # can be directly used as the argument to {Streamer#update_last_entry_and_write_data_descriptor}
      # 
      # _@return_ — a hash of `{crc32, compressed_size, uncompressed_size}`
      sig { returns(T::Hash[T.untyped, T.untyped]) }
      def finish; end

      # sord omit - no YARD return type given, using untyped
      sig { returns(T.untyped) }
      def release_resources_on_failure!; end

      # Writes the given data to the output stream. Allows the object to be used as
      # a target for `IO.copy_stream(from, to)`
      # 
      # _@param_ `bytes` — the binary string to write (part of the uncompressed file)
      # 
      # _@return_ — the number of bytes written (will always be the bytesize of `bytes`)
      sig { params(bytes: String).returns(Integer) }
      def write(bytes); end
    end

    # Sends writes to the given `io` compressed using a `Zlib::Deflate`. Also
    # registers data passing through it in a CRC32 checksum calculator. Is made to be completely
    # interchangeable with the StoredWriter in terms of interface.
    class DeflatedWriter
      include ZipKit::WriteShovel
      include ZipKit::ZlibCleanup
      CRC32_BUFFER_SIZE = T.let(64 * 1024, T.untyped)

      # sord omit - no YARD type given for "io", using untyped
      sig { params(io: T.untyped).void }
      def initialize(io); end

      # Writes the given data into the deflater, and flushes the deflater
      # after having written more than FLUSH_EVERY_N_BYTES bytes of data
      # 
      # _@param_ `data` — data to be written
      # 
      # _@return_ — self
      sig { params(data: String).returns(T.untyped) }
      def <<(data); end

      # Returns the amount of data received for writing, the amount of
      # compressed data written and the CRC32 checksum. The return value
      # can be directly used as the argument to {Streamer#update_last_entry_and_write_data_descriptor}
      # 
      # _@return_ — a hash of `{crc32, compressed_size, uncompressed_size}`
      sig { returns(T::Hash[T.untyped, T.untyped]) }
      def finish; end

      # sord omit - no YARD return type given, using untyped
      sig { returns(T.untyped) }
      def release_resources_on_failure!; end

      # sord warn - "Zlib::Deflater?" does not appear to be a type
      # This method is used to flush and close the native zlib handles
      # should an archiving routine encounter an error. This is necessary,
      # since otherwise unclosed deflaters may hang around in memory
      # indefinitely, creating leaks.
      # 
      # _@param_ `deflater` — the deflater to safely finish and close
      # 
      # _@return_ — void
      sig { params(deflater: SORD_ERROR_ZlibDeflater).returns(T.untyped) }
      def safely_dispose_of_incomplete_deflater(deflater); end

      # Writes the given data to the output stream. Allows the object to be used as
      # a target for `IO.copy_stream(from, to)`
      # 
      # _@param_ `bytes` — the binary string to write (part of the uncompressed file)
      # 
      # _@return_ — the number of bytes written (will always be the bytesize of `bytes`)
      sig { params(bytes: String).returns(Integer) }
      def write(bytes); end
    end
  end

  # An object that fakes just-enough of an IO to be dangerous
  # - or, more precisely, to be useful as a source for the FileReader
  # central directory parser. Effectively we substitute an IO object
  # for an object that fetches parts of the remote file over HTTP using `Range:`
  # headers. The `RemoteIO` acts as an adapter between an object that performs the
  # actual fetches over HTTP and an object that expects a handful of IO methods to be
  # available.
  class RemoteIO
    # sord warn - URI wasn't able to be resolved to a constant in this project
    # _@param_ `url` — the HTTP/HTTPS URL of the object to be retrieved
    sig { params(url: T.any(String, URI)).void }
    def initialize(url); end

    # sord omit - no YARD return type given, using untyped
    # Emulates IO#seek
    # 
    # _@param_ `offset` — absolute offset in the remote resource to seek to
    # 
    # _@param_ `mode` — The seek mode (only SEEK_SET is supported)
    sig { params(offset: Integer, mode: Integer).returns(T.untyped) }
    def seek(offset, mode = IO::SEEK_SET); end

    # Emulates IO#size.
    # 
    # _@return_ — the size of the remote resource
    sig { returns(Integer) }
    def size; end

    # Emulates IO#read, but requires the number of bytes to read
    # The read will be limited to the
    # size of the remote resource relative to the current offset in the IO,
    # so if you are at offset 0 in the IO of size 10, doing a `read(20)`
    # will only return you 10 bytes of result, and not raise any exceptions.
    # 
    # _@param_ `n_bytes` — how many bytes to read, or `nil` to read all the way to the end
    # 
    # _@return_ — the read bytes
    sig { params(n_bytes: T.nilable(Integer)).returns(String) }
    def read(n_bytes = nil); end

    # Returns the current pointer position within the IO
    sig { returns(Integer) }
    def tell; end

    # Only used internally when reading the remote ZIP.
    # 
    # _@param_ `range` — the HTTP range of data to fetch from remote
    # 
    # _@return_ — the response body of the ranged request
    sig { params(range: T::Range[T.untyped]).returns(String) }
    def request_range(range); end

    # For working with S3 it is a better idea to perform a GET request for one byte, since doing a HEAD
    # request needs a different permission - and standard GET presigned URLs are not allowed to perform it
    # 
    # _@return_ — the size of the remote resource, parsed either from Content-Length or Content-Range header
    sig { returns(Integer) }
    def request_object_size; end

    # sord omit - no YARD type given for "a", using untyped
    # sord omit - no YARD type given for "b", using untyped
    # sord omit - no YARD type given for "c", using untyped
    # sord omit - no YARD return type given, using untyped
    sig { params(a: T.untyped, b: T.untyped, c: T.untyped).returns(T.untyped) }
    def clamp(a, b, c); end
  end

  # A low-level ZIP file data writer. You can use it to write out various headers and central directory elements
  # separately. The class handles the actual encoding of the data according to the ZIP format APPNOTE document.
  # 
  # The primary reason the writer is a separate object is because it is kept stateless. That is, all the data that
  # is needed for writing a piece of the ZIP (say, the EOCD record, or a data descriptor) can be written
  # without depending on data available elsewhere. This makes the writer very easy to test, since each of
  # it's methods outputs something that only depends on the method's arguments. For example, we use this
  # to test writing Zip64 files which, when tested in a streaming fashion, would need tricky IO stubs
  # to wind IO objects back and forth by large offsets. Instead, we can just write out the EOCD record
  # with given offsets as arguments.
  # 
  # Since some methods need a lot of data about the entity being written, everything is passed via
  # keyword arguments - this way it is much less likely that you can make a mistake writing something.
  # 
  # Another reason for having a separate Writer is that most ZIP libraries attach the methods for
  # writing out the file headers to some sort of Entry object, which represents a file within the ZIP.
  # However, when you are diagnosing issues with the ZIP files you produce, you actually want to have
  # absolute _most_ of the code responsible for writing the actual encoded bytes available to you on
  # one screen. Altering or checking that code then becomes much, much easier. The methods doing the
  # writing are also intentionally left very verbose - so that you can follow what is happening at
  # all times.
  # 
  # All methods of the writer accept anything that responds to `<<` as `io` argument - you can use
  # that to output to String objects, or to output to Arrays that you can later join together.
  class ZipWriter
    FOUR_BYTE_MAX_UINT = T.let(0xFFFFFFFF, T.untyped)
    TWO_BYTE_MAX_UINT = T.let(0xFFFF, T.untyped)
    ZIP_KIT_COMMENT = T.let(("Written using ZipKit %<version>s" % {version: ZipKit::VERSION}).freeze, T.untyped)
    VERSION_MADE_BY = T.let(52, T.untyped)
    VERSION_NEEDED_TO_EXTRACT = T.let(20, T.untyped)
    VERSION_NEEDED_TO_EXTRACT_ZIP64 = T.let(45, T.untyped)
    DEFAULT_FILE_UNIX_PERMISSIONS = T.let(0o644, T.untyped)
    DEFAULT_DIRECTORY_UNIX_PERMISSIONS = T.let(0o755, T.untyped)
    FILE_TYPE_FILE = T.let(0o10, T.untyped)
    FILE_TYPE_DIRECTORY = T.let(0o04, T.untyped)
    MADE_BY_SIGNATURE = T.let(begin
  # A combination of the VERSION_MADE_BY low byte and the OS type high byte
  os_type = 3 # UNIX
  [VERSION_MADE_BY, os_type].pack("CC").freeze
end, T.untyped)

    # sord duck - #<< looks like a duck type, replacing with untyped
    # Writes the local file header, that precedes the actual file _data_.
    # 
    # _@param_ `io` — the buffer to write the local file header to
    # 
    # _@param_ `filename` — the name of the file in the archive
    # 
    # _@param_ `compressed_size` — The size of the compressed (or stored) data - how much space it uses in the ZIP
    # 
    # _@param_ `uncompressed_size` — The size of the file once extracted
    # 
    # _@param_ `crc32` — The CRC32 checksum of the file
    # 
    # _@param_ `mtime` — the modification time to be recorded in the ZIP
    # 
    # _@param_ `gp_flags` — bit-packed general purpose flags
    # 
    # _@param_ `storage_mode` — 8 for deflated, 0 for stored...
    # 
    # _@param_ `extended_timestamp` — whether to add the extended timestamp ("UT") extra field. The DOS date and time get written regardless, but they carry local time with 2-second precision - which is why the extra field is there by default. Some formats built on top of ZIP forbid extra fields on certain entries though: EPUB (OCF) and OpenDocument require their `mimetype` entry to have none. Normally `Streamer` decides this for you, see the `ocf:` option of {Streamer#initialize}
    sig do
      params(
        io: T.untyped,
        filename: String,
        compressed_size: Integer,
        uncompressed_size: Integer,
        crc32: Integer,
        gp_flags: Integer,
        mtime: Time,
        storage_mode: Integer,
        extended_timestamp: T::Boolean
      ).void
    end
    def write_local_file_header(io:, filename:, compressed_size:, uncompressed_size:, crc32:, gp_flags:, mtime:, storage_mode:, extended_timestamp: true); end

    # sord duck - #<< looks like a duck type, replacing with untyped
    # sord omit - no YARD type given for "local_file_header_location:", using untyped
    # sord omit - no YARD type given for "storage_mode:", using untyped
    # Writes the file header for the central directory, for a particular file in the archive. When writing out this data,
    # ensure that the CRC32 and both sizes (compressed/uncompressed) are correct for the entry in question.
    # 
    # _@param_ `io` — the buffer to write the local file header to
    # 
    # _@param_ `filename` — the name of the file in the archive
    # 
    # _@param_ `compressed_size` — The size of the compressed (or stored) data - how much space it uses in the ZIP
    # 
    # _@param_ `uncompressed_size` — The size of the file once extracted
    # 
    # _@param_ `crc32` — The CRC32 checksum of the file
    # 
    # _@param_ `mtime` — the modification time to be recorded in the ZIP
    # 
    # _@param_ `gp_flags` — bit-packed general purpose flags
    # 
    # _@param_ `unix_permissions` — the permissions for the file, or nil for the default to be used
    # 
    # _@param_ `extended_timestamp` — whether to add the extended timestamp ("UT") extra field, see {#write_local_file_header}
    sig do
      params(
        io: T.untyped,
        local_file_header_location: T.untyped,
        gp_flags: Integer,
        storage_mode: T.untyped,
        compressed_size: Integer,
        uncompressed_size: Integer,
        mtime: Time,
        crc32: Integer,
        filename: String,
        unix_permissions: T.nilable(Integer),
        extended_timestamp: T::Boolean
      ).void
    end
    def write_central_directory_file_header(io:, local_file_header_location:, gp_flags:, storage_mode:, compressed_size:, uncompressed_size:, mtime:, crc32:, filename:, unix_permissions: nil, extended_timestamp: true); end

    # sord duck - #<< looks like a duck type, replacing with untyped
    # Writes the data descriptor following the file data for a file whose local file header
    # was written with general-purpose flag bit 3 set. If the one of the sizes exceeds the Zip64 threshold,
    # the data descriptor will have the sizes written out as 8-byte values instead of 4-byte values.
    # 
    # _@param_ `io` — the buffer to write the local file header to
    # 
    # _@param_ `crc32` — The CRC32 checksum of the file
    # 
    # _@param_ `compressed_size` — The size of the compressed (or stored) data - how much space it uses in the ZIP
    # 
    # _@param_ `uncompressed_size` — The size of the file once extracted
    sig do
      params(
        io: T.untyped,
        compressed_size: Integer,
        uncompressed_size: Integer,
        crc32: Integer
      ).void
    end
    def write_data_descriptor(io:, compressed_size:, uncompressed_size:, crc32:); end

    # sord duck - #<< looks like a duck type, replacing with untyped
    # Writes the "end of central directory record" (including the Zip6 salient bits if necessary)
    # 
    # _@param_ `io` — the buffer to write the central directory to.
    # 
    # _@param_ `start_of_central_directory_location` — byte offset of the start of central directory form the beginning of ZIP file
    # 
    # _@param_ `central_directory_size` — the size of the central directory (only file headers) in bytes
    # 
    # _@param_ `num_files_in_archive` — How many files the archive contains
    # 
    # _@param_ `comment` — the comment for the archive (defaults to ZIP_KIT_COMMENT)
    sig do
      params(
        io: T.untyped,
        start_of_central_directory_location: Integer,
        central_directory_size: Integer,
        num_files_in_archive: Integer,
        comment: String
      ).void
    end
    def write_end_of_central_directory(io:, start_of_central_directory_location:, central_directory_size:, num_files_in_archive:, comment: ZIP_KIT_COMMENT); end

    # Writes the Zip64 extra field for the local file header. Will be used by `write_local_file_header` when any sizes given to it warrant that.
    # 
    # _@param_ `compressed_size` — The size of the compressed (or stored) data - how much space it uses in the ZIP
    # 
    # _@param_ `uncompressed_size` — The size of the file once extracted
    sig { params(compressed_size: Integer, uncompressed_size: Integer).returns(String) }
    def zip_64_extra_for_local_file_header(compressed_size:, uncompressed_size:); end

    # sord omit - no YARD type given for "mtime", using untyped
    # sord omit - no YARD return type given, using untyped
    # Writes the extended timestamp information field for local headers.
    # 
    # The spec defines 2
    # different formats - the one for the local file header can also accomodate the
    # atime and ctime, whereas the one for the central directory can only take
    # the mtime - and refers the reader to the local header extra to obtain the
    # remaining times
    sig { params(mtime: T.untyped).returns(T.untyped) }
    def timestamp_extra_for_local_file_header(mtime); end

    # Writes the Zip64 extra field for the central directory header.It differs from the extra used in the local file header because it
    # also contains the location of the local file header in the ZIP as an 8-byte int.
    # 
    # _@param_ `compressed_size` — The size of the compressed (or stored) data - how much space it uses in the ZIP
    # 
    # _@param_ `uncompressed_size` — The size of the file once extracted
    # 
    # _@param_ `local_file_header_location` — Byte offset of the start of the local file header from the beginning of the ZIP archive
    sig { params(compressed_size: Integer, uncompressed_size: Integer, local_file_header_location: Integer).returns(String) }
    def zip_64_extra_for_central_directory_file_header(compressed_size:, uncompressed_size:, local_file_header_location:); end

    # sord omit - no YARD type given for "t", using untyped
    # sord omit - no YARD return type given, using untyped
    sig { params(t: T.untyped).returns(T.untyped) }
    def to_binary_dos_time(t); end

    # sord omit - no YARD type given for "t", using untyped
    # sord omit - no YARD return type given, using untyped
    sig { params(t: T.untyped).returns(T.untyped) }
    def to_binary_dos_date(t); end

    # sord omit - no YARD type given for "unix_permissions_int", using untyped
    # sord omit - no YARD type given for "file_type_int", using untyped
    # sord omit - no YARD return type given, using untyped
    sig { params(unix_permissions_int: T.untyped, file_type_int: T.untyped).returns(T.untyped) }
    def generate_external_attrs(unix_permissions_int, file_type_int); end

    # Collects the values of a ZIP record and packs them all with a single `Array#pack`.
    # Packing value-by-value allocates an Array and a String per value, and the ZIP headers have lots of values.
    # All integers are little-endian, as the ZIP format wants them.
    class PackBuffer
      sig { void }
      def initialize; end

      # _@param_ `value` — a 1-byte unsigned int
      sig { params(value: Integer).returns(T.self_type) }
      def uint1(value); end

      # _@param_ `value` — a 2-byte unsigned int
      sig { params(value: Integer).returns(T.self_type) }
      def uint2(value); end

      # _@param_ `value` — a 4-byte unsigned int
      sig { params(value: Integer).returns(T.self_type) }
      def uint4(value); end

      # _@param_ `value` — an 8-byte unsigned int
      sig { params(value: Integer).returns(T.self_type) }
      def uint8(value); end

      # _@param_ `value` — a 4-byte signed int
      sig { params(value: Integer).returns(T.self_type) }
      def int4(value); end

      # _@param_ `value` — a String whose bytes get appended as-is, regardless of its encoding
      sig { params(value: String).returns(T.self_type) }
      def bytes(value); end

      # _@return_ — the packed values in binary encoding
      sig { returns(String) }
      def b; end

      # sord omit - no YARD type given for "value", using untyped
      # sord omit - no YARD type given for "packspec", using untyped
      # sord omit - no YARD return type given, using untyped
      sig { params(value: T.untyped, packspec: T.untyped).returns(T.untyped) }
      def append(value, packspec); end
    end
  end

  # Acts as a converter between callers which send data to the `#<<` method (such as all the ZipKit
  # writer methods, which push onto anything), and a given block. Every time `#<<` gets called on the BlockWrite,
  # the block given to the constructor will be called with the same argument. ZipKit uses this object
  # when integrating with Rack and in the OutputEnumerator. Normally you wouldn't need to use it manually but
  # you always can. BlockWrite will also ensure the binary string encoding is forced onto any string
  # that passes through it.
  # 
  # For example, you can create a Rack response body like so:
  # 
  #     class MyRackResponse
  #       def each
  #         writer = ZipKit::BlockWrite.new {|chunk| yield(chunk) }
  #         writer << "Hello" << "world" << "!"
  #       end
  #     end
  #     [200, {}, MyRackResponse.new]
  class BlockWrite
    include ZipKit::WriteShovel

    # Creates a new BlockWrite.
    # 
    # _@param_ `block` — The block that will be called when this object receives the `<<` message
    sig { params(block: T.proc.params(bytes: String).void).void }
    def initialize(&block); end

    # sord omit - no YARD return type given, using untyped
    # Make sure those methods raise outright. These are not created with define_method,
    # because methods defined with a block can't be called from a non-main Ractor
    sig { returns(T.untyped) }
    def seek; end

    # sord omit - no YARD return type given, using untyped
    sig { returns(T.untyped) }
    def pos=; end

    # sord omit - no YARD return type given, using untyped
    sig { returns(T.untyped) }
    def to_s; end

    # Sends a string through to the block stored in the BlockWrite.
    # 
    # _@param_ `buf` — the string to write. Note that a zero-length String will not be forwarded to the block, as it has special meaning when used with chunked encoding (it indicates the end of the stream).
    sig { params(buf: String).returns(ZipKit::BlockWrite) }
    def <<(buf); end

    # Writes the given data to the output stream. Allows the object to be used as
    # a target for `IO.copy_stream(from, to)`
    # 
    # _@param_ `bytes` — the binary string to write (part of the uncompressed file)
    # 
    # _@return_ — the number of bytes written (will always be the bytesize of `bytes`)
    sig { params(bytes: String).returns(Integer) }
    def write(bytes); end
  end

  # A very barebones ZIP file reader. Is made for maximum interoperability, but at the same
  # time we attempt to keep it somewhat concise.
  # 
  # ## REALLY CRAZY IMPORTANT STUFF: SECURITY IMPLICATIONS
  # 
  # Please **BEWARE** - using this is a security risk if you are reading files that have been
  # supplied by users. This implementation has _not_ been formally verified for correctness.
  # 
  # By default the reader refuses archives which look like they have been crafted to attack you: ZIP bombs,
  # overlapping entries, spoofed sizes, paths which lead outside of the directory you unpack to and
  # so forth. It raises {SuspiciousArchive} when it finds one, and the message explains what the suspected
  # attack is. See {SanityCheck} for the list of what we look for, and for how to turn it off or adjust it
  # with the `validate:` option.
  # 
  # Some archives are odd, but not in a way which affects reading them with `FileReader`. For example, the local header
  # of an entry can have a different filename than the central directory. That does not raise, but if you want to
  # know - for example because another program is going to open the same archive - see {Archive#anomalies}.
  # 
  # There are still things you need to take care of:
  # 
  # * Set the limit of `:excessive_uncompressed_size`, there is none by default. A large archive can
  #   contain a lot of data without there being anything suspicious about it.
  # * An archive can contain other archives. The reader does not open those, but if you do - every one of
  #   them needs to be validated, and you need to limit how deep you go. Some archives contain themselves.
  # * With `read_local_headers: false` overlaps only get detected based on the least amount of space the entries take.
  # * An archive can contain symlinks and devices, and files which want to be setuid. The reader does not refuse those,
  #   and they are harmless if you extract them as if they were files. But if you want to recreate them, look at the entry
  #   first - see {ZipEntry#symlink?}, {ZipEntry#special_file?} and {ZipEntry#special_permissions?} - and use
  #   {SymlinkResolver} to make sure that a symlink does not lead outside of the archive. If you do not expect any symlinks,
  #   refuse them with `SanityCheck.default.raise_on(:symlink)`.
  # 
  # ## Usage
  # 
  #     File.open('zipfile.zip', 'rb') do |f|
  #       archive = ZipKit::FileReader.read_zip_structure(io: f)
  #       archive.each do |e|
  #         next unless e.file? # Skip directories, symlinks and devices
  #         FileUtils.mkdir_p(File.dirname(e.filename))
  #         File.open(e.filename, 'wb') do |extracted_file|
  #           ex = e.extractor_from(f)
  #           extracted_file << ex.extract(1024 * 1024) until ex.eof?
  #         end
  #       end
  #     end
  # 
  # ## Supported features
  # 
  # * Deflate and stored storage modes
  # * Zip64 (extra fields and offsets)
  # * Data descriptors
  # 
  # ## Unsupported features
  # 
  # * Archives split over multiple disks/files
  # * Any ZIP encryption
  # * Conversion of filenames. You get the bytes which are in the archive, in binary encoding. By default those are
  #   guaranteed to be valid UTF-8, and the InfoZIP filename extra field only gets compared with them
  # 
  # ## Mode of operation
  # 
  # By default, `FileReader` _ignores_ the data in local file headers (as it is
  # often unreliable). It reads the ZIP file "from the tail", finds the
  # end-of-central-directory signatures, then reads the central directory entries,
  # reconstitutes the entries with their filenames, attributes and so on, and
  # sets these entries up with the absolute _offsets_ into the source file/IO object.
  # These offsets can then be used to extract the actual compressed data of
  # the files and to expand it.
  # 
  # ## Recovering damaged or incomplete ZIP files
  # 
  # If the ZIP file you are trying to read does not contain the central directory
  # records `read_zip_structure` will not work, since it starts the read process
  # from the EOCD marker at the end of the central directory and then crawls
  # "back" in the IO to figure out the rest. You can explicitly apply a fallback
  # for reading the archive "straight ahead" instead using `read_zip_straight_ahead`
  # - the method will instead scan your IO from the very start, skipping over
  # the actual entry data. This is less efficient than central directory parsing since
  # it involves a much larger number of reads (1 read from the IO per entry in the ZIP).
  class FileReader
    Error = T.let(Class.new(StandardError), T.untyped)
    ReadError = T.let(Class.new(Error), T.untyped)
    UnsupportedFeature = T.let(Class.new(Error), T.untyped)
    InvalidStructure = T.let(Class.new(ReadError), T.untyped)
    LocalHeaderPending = T.let(Class.new(Error) do
  def message
    "The compressed data offset is not available (local header has not been read)"
  end
end, T.untyped)
    MissingEOCD = T.let(Class.new(Error) do
  def message
    "Could not find the EOCD signature in the buffer - maybe a malformed ZIP file"
  end
end, T.untyped)
    C_UINT4 = T.let("V", T.untyped)
    C_UINT2 = T.let("v", T.untyped)
    C_UINT8 = T.let("Q<", T.untyped)
    LOCAL_HEADER_FIXED_FIELDS_UNPACKSPEC = T.let("VvvvvvVVVvv", T.untyped)
    SIZE_OF_LOCAL_HEADER_FIXED_FIELDS = T.let(30, T.untyped)
    CDIR_ENTRY_FIXED_FIELDS_UNPACKSPEC = T.let("VvvvvvvVVVvvvvvVV", T.untyped)
    SIZE_OF_CDIR_ENTRY_FIXED_FIELDS = T.let(46, T.untyped)
    MAX_SIZE_OF_CDIR_ENTRY = T.let(SIZE_OF_CDIR_ENTRY_FIXED_FIELDS + (3 * 0xFFFF), T.untyped)
    MAX_END_OF_CENTRAL_DIRECTORY_RECORD_SIZE = T.let(4 + # Offset of the start of central directory
4 + # Size of the central directory
2 + # Number of files in the cdir
4 + # End-of-central-directory signature
2 + # Number of this disk
2 + # Number of disk with the start of cdir
2 + # Number of files in the cdir of this disk
2 + # The comment size
0xFFFF, T.untyped)
    MAX_EOCD_CANDIDATES = T.let(16, T.untyped)
    MAX_CENTRAL_DIRECTORY_SIZE_ERROR = T.let(0xFFFF, T.untyped)
    LOCAL_HEADER_READ_SIZE = T.let(4 * 1024, T.untyped)
    SIZE_OF_EXTRA_FIELD_RECORD_HEADER = T.let(2 + # Header ID
2, T.untyped)
    SIZE_OF_USABLE_EOCD_RECORD = T.let(4 + # Signature
2 + # Number of this disk
2 + # Number of the disk with the EOCD record
2 + # Number of entries in the central directory of this disk
2 + # Number of entries in the central directory total
4 + # Size of the central directory
4, T.untyped)
    SIZE_OF_USABLE_ZIP64_EOCD_RECORD = T.let(2 + # Version made by
2 + # Version needed to extract
4 + # Number of this disk
4 + # Number of the disk with the EOCD record
8 + # Number of entries in the central directory of this disk
8 + # Number of entries in the central directory total
8 + # Size of the central directory
8, T.untyped)

    # sord duck - #tell looks like a duck type, replacing with untyped
    # sord duck - #seek looks like a duck type, replacing with untyped
    # sord duck - #read looks like a duck type, replacing with untyped
    # sord duck - #size looks like a duck type, replacing with untyped
    # Parse an IO handle to a ZIP archive into an array of Entry objects.
    # 
    # _@param_ `io` — an IO-ish object
    # 
    # _@param_ `read_local_headers` — whether the local headers must be read upfront. When reading a locally available ZIP file this option will not have much use since the small reads from the file handle are not going to be that important. However, if you are using remote reads to decipher a ZIP file located on an HTTP server, the operation _must_ perform an HTTP request for _each entry in the ZIP file_ to determine where the actual file data starts. This, for a ZIP archive of 1000 files, will incur 1000 extra HTTP requests - which you might not want to perform upfront, or - at least - not want to perform _at once_. When the option is set to `false`, the entries will raise {LocalHeaderPending} when you attempt to access their compressed data offset in the ZIP (since the reads have not been performed yet). As a rule, this option can be left in it's default setting (`true`) unless you want to _only_ read the central directory, or you need to limit the number of HTTP requests.
    # 
    # _@param_ `validate` — what to do about anomalies. `:raise` raises for the harmful ones and records the rest, `:record` only records, and `:VERY_DANGEROUSLY_IGNORE` does not look for any. Use a {SanityCheck} to choose per anomaly, or to adjust the limits
    # 
    # _@return_ — the entries within the ZIP being parsed, and the anomalies
    sig { params(io: T.untyped, read_local_headers: T::Boolean, validate: T.any(Symbol, SanityCheck)).returns(Archive) }
    def read_zip_structure(io:, read_local_headers: true, validate: :raise); end

    # sord duck - #tell looks like a duck type, replacing with untyped
    # sord duck - #read looks like a duck type, replacing with untyped
    # sord duck - #seek looks like a duck type, replacing with untyped
    # Sometimes you might encounter truncated ZIP files, which do not contain
    # any central directory whatsoever - or where the central directory is
    # truncated. In that case, employing the technique of reading the ZIP
    # "from the end" is impossible, and the only recourse is reading each
    # local file header in sucession. If the entries in such a ZIP use data
    # descriptors, you would need to scan after the entry until you encounter
    # the data descriptor signature - and that might be unreliable at best.
    # Therefore, this reading technique does not support data descriptors.
    # It can however recover the entries you still can read if these entries
    # contain all the necessary information about the contained file.
    # 
    # headers from
    # 
    # _@param_ `io` — the IO-ish object to read the local file
    # 
    # _@param_ `validate` — what to do about anomalies, see {#read_zip_structure}. What needs the central directory does not get looked at. By default several entries with the same path get recorded and do not raise: if writing a file failed and got retried ({ZipKit::Streamer#rollback!}) both attempts are going to be there, and only the central directory knows which one is good.
    # 
    # _@return_ — the entries that could be recovered before hitting EOF, and the anomalies
    sig { params(io: T.untyped, validate: T.any(Symbol, SanityCheck)).returns(Archive) }
    def read_zip_straight_ahead(io:, validate: :raise); end

    # sord duck - #read looks like a duck type, replacing with untyped
    # Parse the local header entry and get the offset in the IO at which the
    # actual compressed data of the file starts within the ZIP.
    # The method will read the local header for the file, starting at the
    # given offset, and will then compute its size. That size plus the local header offset
    # given will be the compressed data offset of the entry (read starting at
    # this offset to get the data).
    # 
    # the compressed data offset
    # 
    # _@param_ `io` — an IO-ish object the ZIP file can be read from
    # 
    # _@return_ — the parsed local header entry and
    sig { params(io: T.untyped).returns(T::Array[T.any(ZipEntry, Integer)]) }
    def read_local_file_header(io:); end

    # sord duck - #seek looks like a duck type, replacing with untyped
    # sord duck - #read looks like a duck type, replacing with untyped
    # sord omit - no YARD return type given, using untyped
    # Get the offset in the IO at which the actual compressed data of the file
    # starts within the ZIP. The method will read the local header for the file,
    # starting at the given offset, and will then compute its size. That size plus the local
    # header offset given will be the compressed data offset of the entry
    # (read starting at this offset to get the data).
    # 
    # local file header is supposed to begin @return [Integer] absolute offset
    # (0-based) of where the compressed data begins for this file within the ZIP
    # 
    # _@param_ `io` — an IO-ish object the ZIP file can be read from
    # 
    # _@param_ `local_file_header_offset` — absolute offset (0-based) where the
    sig { params(io: T.untyped, local_file_header_offset: Integer).returns(T.untyped) }
    def get_compressed_data_offset(io:, local_file_header_offset:); end

    # Parse an IO handle to a ZIP archive into an array of Entry objects, reading from the end
    # of the IO object.
    # 
    # _@param_ `options` — any options the instance method of the same name accepts
    # 
    # _@return_ — an array of entries within the ZIP being parsed
    # 
    # _@see_ `#read_zip_structure`
    sig { params(options: T::Hash[T.untyped, T.untyped]).returns(T::Array[ZipEntry]) }
    def self.read_zip_structure(**options); end

    # Parse an IO handle to a ZIP archive into an array of Entry objects, reading from the start of
    # the file and parsing local file headers one-by-one
    # 
    # _@param_ `options` — any options the instance method of the same name accepts
    # 
    # _@return_ — an array of entries within the ZIP being parsed
    # 
    # _@see_ `#read_zip_straight_ahead`
    sig { params(options: T::Hash[T.untyped, T.untyped]).returns(T::Array[ZipEntry]) }
    def self.read_zip_straight_ahead(**options); end

    # sord omit - no YARD type given for "io", using untyped
    # sord omit - no YARD type given for "detector", using untyped
    # sord omit - no YARD return type given, using untyped
    sig { params(io: T.untyped, detector: T.untyped).returns(T.untyped) }
    def recover_entries(io, detector); end

    # sord omit - no YARD type given for "io", using untyped
    # sord omit - no YARD type given for "offset", using untyped
    # sord omit - no YARD return type given, using untyped
    sig { params(io: T.untyped, offset: T.untyped).returns(T.untyped) }
    def read_signature_at(io, offset); end

    # sord omit - no YARD type given for "entries", using untyped
    # sord omit - no YARD type given for "io", using untyped
    # sord omit - no YARD type given for "detector", using untyped
    # sord omit - no YARD type given for "cdir_location", using untyped
    # sord omit - no YARD return type given, using untyped
    sig do
      params(
        entries: T.untyped,
        io: T.untyped,
        detector: T.untyped,
        cdir_location: T.untyped
      ).returns(T.untyped)
    end
    def read_local_headers(entries, io, detector, cdir_location); end

    # sord omit - no YARD type given for "io", using untyped
    # sord omit - no YARD return type given, using untyped
    sig { params(io: T.untyped).returns(T.untyped) }
    def skip_ahead_2(io); end

    # sord omit - no YARD type given for "io", using untyped
    # sord omit - no YARD return type given, using untyped
    sig { params(io: T.untyped).returns(T.untyped) }
    def skip_ahead_4(io); end

    # sord omit - no YARD type given for "io", using untyped
    # sord omit - no YARD return type given, using untyped
    sig { params(io: T.untyped).returns(T.untyped) }
    def skip_ahead_8(io); end

    # sord omit - no YARD type given for "io", using untyped
    # sord omit - no YARD type given for "absolute_pos", using untyped
    # sord omit - no YARD return type given, using untyped
    sig { params(io: T.untyped, absolute_pos: T.untyped).returns(T.untyped) }
    def seek(io, absolute_pos); end

    # sord omit - no YARD type given for "io", using untyped
    # sord omit - no YARD type given for "signature_magic_number", using untyped
    # sord omit - no YARD return type given, using untyped
    sig { params(io: T.untyped, signature_magic_number: T.untyped).returns(T.untyped) }
    def assert_signature(io, signature_magic_number); end

    # sord omit - no YARD type given for "readback", using untyped
    # sord omit - no YARD type given for "signature_magic_number", using untyped
    # sord omit - no YARD return type given, using untyped
    sig { params(readback: T.untyped, signature_magic_number: T.untyped).returns(T.untyped) }
    def assert_signature_value(readback, signature_magic_number); end

    # sord omit - no YARD type given for "io", using untyped
    # sord omit - no YARD type given for "n", using untyped
    # sord omit - no YARD return type given, using untyped
    sig { params(io: T.untyped, n: T.untyped).returns(T.untyped) }
    def skip_ahead_n(io, n); end

    # sord omit - no YARD type given for "io", using untyped
    # sord omit - no YARD type given for "n_bytes", using untyped
    # sord omit - no YARD return type given, using untyped
    sig { params(io: T.untyped, n_bytes: T.untyped).returns(T.untyped) }
    def read_n(io, n_bytes); end

    # sord omit - no YARD type given for "io", using untyped
    # sord omit - no YARD return type given, using untyped
    sig { params(io: T.untyped).returns(T.untyped) }
    def read_2b(io); end

    # sord omit - no YARD type given for "io", using untyped
    # sord omit - no YARD return type given, using untyped
    sig { params(io: T.untyped).returns(T.untyped) }
    def read_4b(io); end

    # sord omit - no YARD type given for "io", using untyped
    # sord omit - no YARD return type given, using untyped
    sig { params(io: T.untyped).returns(T.untyped) }
    def read_8b(io); end

    # sord omit - no YARD type given for "io", using untyped
    # sord omit - no YARD return type given, using untyped
    sig { params(io: T.untyped).returns(T.untyped) }
    def read_cdir_entry(io); end

    # sord omit - no YARD type given for "file_io", using untyped
    # sord omit - no YARD type given for "zip_file_size", using untyped
    # sord omit - no YARD type given for "detector", using untyped
    # sord omit - no YARD return type given, using untyped
    sig { params(file_io: T.untyped, zip_file_size: T.untyped, detector: T.untyped).returns(T.untyped) }
    def get_eocd_offset(file_io, zip_file_size, detector); end

    # sord omit - no YARD type given for "io", using untyped
    # sord omit - no YARD type given for "eocd_offsets", using untyped
    # sord omit - no YARD type given for "detector", using untyped
    # sord omit - no YARD return type given, using untyped
    # An archive stored inside of this one has an EOCD record too, and if its comment size happens to match we will
    # find that one first. But its offsets count from the start of the inner archive, so it leads nowhere.
    sig { params(io: T.untyped, eocd_offsets: T.untyped, detector: T.untyped).returns(T.untyped) }
    def pick_eocd_offset(io, eocd_offsets, detector); end

    # sord omit - no YARD type given for "io", using untyped
    # sord omit - no YARD type given for "tail", using untyped
    # sord omit - no YARD type given for "tail_offset", using untyped
    # sord omit - no YARD type given for "detector", using untyped
    # sord omit - no YARD return type given, using untyped
    # Without a comment of the right size the signature alone proves nothing, so only accept
    # a record which leads to a central directory
    sig do
      params(
        io: T.untyped,
        tail: T.untyped,
        tail_offset: T.untyped,
        detector: T.untyped
      ).returns(T.untyped)
    end
    def find_damaged_eocd_offset(io, tail, tail_offset, detector); end

    # sord omit - no YARD type given for "io", using untyped
    # sord omit - no YARD type given for "eocd_offset", using untyped
    # sord omit - no YARD type given for "detector", using untyped
    # sord omit - no YARD return type given, using untyped
    # If the archive says it is empty then it is, and everything in front of the EOCD record is filler. We only tell that there
    # may have been files once
    sig { params(io: T.untyped, eocd_offset: T.untyped, detector: T.untyped).returns(T.untyped) }
    def detect_hidden_central_directory(io, eocd_offset, detector); end

    # sord omit - no YARD type given for "io", using untyped
    # sord omit - no YARD type given for "eocd_offset", using untyped
    # sord omit - no YARD return type given, using untyped
    # The last value is the offset of the Zip64 EOCD record, or nil if there is none
    sig { params(io: T.untyped, eocd_offset: T.untyped).returns(T.untyped) }
    def read_end_of_central_directory(io, eocd_offset); end

    # sord omit - no YARD type given for "io", using untyped
    # sord omit - no YARD type given for "eocd_offset", using untyped
    sig { params(io: T.untyped, eocd_offset: T.untyped).returns(T::Boolean) }
    def eocd_leads_to_central_directory?(io, eocd_offset); end

    # sord omit - no YARD type given for "io", using untyped
    # sord omit - no YARD type given for "offset", using untyped
    # sord omit - no YARD type given for "cdir_end", using untyped
    # Tells whether there is a central directory entry at the offset, which leads to an actual local header
    sig { params(io: T.untyped, offset: T.untyped, cdir_end: T.untyped).returns(T::Boolean) }
    def central_directory_at?(io, offset, cdir_end); end

    # sord omit - no YARD type given for "of_substring", using untyped
    # sord omit - no YARD type given for "in_string", using untyped
    # sord omit - no YARD return type given, using untyped
    sig { params(of_substring: T.untyped, in_string: T.untyped).returns(T.untyped) }
    def all_indices_of_substr_in_str(of_substring, in_string); end

    # sord omit - no YARD type given for "in_str", using untyped
    # sord omit - no YARD return type given, using untyped
    # We have to scan the maximum possible number
    # of bytes that the EOCD can theoretically occupy including the comment after it,
    # and we have to find a combination of:
    #   [EOCD signature, <some ZIP medatata>, comment byte size, comment of size]
    # at the end. To do so, we first find all indices of the signature in the trailer
    # string, and then check whether the bytestring starting at the signature and
    # ending at the end of string satisfies that given pattern.
    sig { params(in_str: T.untyped).returns(T.untyped) }
    def locate_eocd_signatures(in_str); end

    # sord omit - no YARD type given for "file_io", using untyped
    # sord omit - no YARD type given for "eocd_offset", using untyped
    # sord omit - no YARD return type given, using untyped
    # Find the Zip64 EOCD locator segment offset. Do this by seeking backwards from the
    # EOCD record in the archive by fixed offsets
    #          get_zip64_eocd_location is too high. [15.17/15]
    sig { params(file_io: T.untyped, eocd_offset: T.untyped).returns(T.untyped) }
    def get_zip64_eocd_location(file_io, eocd_offset); end

    # sord omit - no YARD type given for "io", using untyped
    # sord omit - no YARD type given for "zip64_end_of_cdir_location", using untyped
    # sord omit - no YARD type given for "eocd_offset", using untyped
    # sord omit - no YARD return type given, using untyped
    # num_files_and_central_directory_offset_zip64 is too high. [21.12/15]
    sig { params(io: T.untyped, zip64_end_of_cdir_location: T.untyped, eocd_offset: T.untyped).returns(T.untyped) }
    def num_files_and_central_directory_offset_zip64(io, zip64_end_of_cdir_location, eocd_offset); end

    # sord omit - no YARD type given for "file_io", using untyped
    # sord omit - no YARD type given for "eocd_offset", using untyped
    # sord omit - no YARD return type given, using untyped
    # Start of the central directory offset
    sig { params(file_io: T.untyped, eocd_offset: T.untyped).returns(T.untyped) }
    def num_files_and_central_directory_offset(file_io, eocd_offset); end

    # sord omit - no YARD return type given, using untyped
    # Is provided as a stub to be overridden in a subclass if you need it. Will report
    # during various stages of reading. The log message is contained in the return value
    # of `yield` in the method (the log messages are lazy-evaluated).
    sig { returns(T.untyped) }
    def log; end

    # sord omit - no YARD type given for "extra_fields_str", using untyped
    # sord omit - no YARD return type given, using untyped
    # Extra fields are, per APPNOTE 4.5.1, a flat sequence of records - each one a 2-byte
    # header ID, a 2-byte length of the record payload, and then that many bytes of payload.
    # The spec makes no provision for padding or filler bytes between the records, but ZIP
    # files in the wild do contain them. The best known source is entry alignment: Android's
    # `zipalign` used to pad the extra field of the local file header with zero bytes to push
    # the compressed data onto a 4-byte boundary (the tagged alignment extra field, 0xD935,
    # only arrived later with `apksigner`). Padding to 4 bytes happens to be harmless for us,
    # since 4 zero bytes parse as a record with header ID 0 and an empty payload - but padding
    # to any other boundary leaves a remainder too short to be a record header, and a record
    # whose declared payload length runs past the end of the extra field is just as possible.
    # 
    # Other implementations treat the extra field as advisory and stop parsing instead of
    # rejecting the archive:
    # 
    # * Go's `archive/zip` loops `for len(extra) >= 4` and breaks out of it when a record
    #   declares more payload than is left, under the comment "Other zip authors might not
    #   even follow the basic format, and we'll just ignore the Extra content in that case"
    # * Python's `zipfile` loops `while len(extra) >= 4` (it does raise `BadZipFile` on a
    #   payload length which overruns the field, however)
    # * Info-ZIP's `unzip` loops while at least `EB_HEADSIZE` bytes remain
    # 
    # So do we: we stop at the first thing which cannot be a well-formed record. This can
    # never lose us a record we would otherwise have recognised, as what we skip is by
    # definition too short to be one.
    sig { params(extra_fields_str: T.untyped).returns(T.untyped) }
    def parse_out_extra_fields(extra_fields_str); end

    # Raised when an archive looks like it has been crafted to attack whoever reads it. The message
    # explains the suspected mechanism, and how to read the archive regardless.
    class SuspiciousArchive < ZipKit::FileReader::InvalidStructure
      # _@param_ `anomaly` — what is wrong with the archive
      sig { params(anomaly: Anomaly).void }
      def initialize(anomaly); end

      # _@return_ — the name of the anomaly, see {SanityCheck}
      sig { returns(Symbol) }
      def kind; end

      # _@return_ — the offending entry, if the problem is with a specific entry
      sig { returns(T.nilable(ZipEntry)) }
      def entry; end

      # _@return_ — what we have found
      sig { returns(Anomaly) }
      attr_reader :anomaly
    end

    # Raised by {SymlinkResolver} if a symlink does not lead to something inside of the archive
    class UnsafeSymlink < ZipKit::FileReader::SuspiciousArchive
    end

    # Something which is wrong with an archive, or odd about it. Every kind of anomaly is a subclass, which knows how to
    # detect it and explains what it is:
    # 
    #     Anomaly::PathTraversal.detect_all(entries: entries) #=> [#<PathTraversal ...>, ...]
    # 
    # Some anomalies can harm the code which reads the archive or extracts the files, and `FileReader` raises
    # {ZipKit::FileReader::SuspiciousArchive} when it finds one. The others do not affect us. Those only get recorded, and are
    # available from {ZipKit::FileReader::Archive#anomalies}. Use a {ZipKit::FileReader::SanityCheck} to choose what happens for every one of them.
    # 
    #     archive = FileReader.read_zip_structure(io: f)
    #     archive.anomalies.each { |anomaly| logger.info { anomaly.message } }
    #     archive.anomalies.grep(FileReader::Anomaly::LocalHeaderMismatch).map(&:entry)
    # 
    # To add an anomaly, create a subclass and add it to the list for the stage of reading where everything
    # it needs is available (see {ZipKit::FileReader::AnomalyDetector}).
    class Anomaly
      MAX_QUOTED_CHARACTERS = T.let(128, T.untyped)
      INVISIBLE_CHARACTERS = T.let(/[\u0080-\u009F\u2028\u2029\u202A-\u202E\u2066-\u2069\u200B\u2060\uFEFF]/, T.untyped)

      # sord omit - no YARD type given for "message", using untyped
      # sord omit - no YARD type given for "entry:", using untyped
      sig { params(message: T.untyped, entry: T.untyped).void }
      def initialize(message, entry: nil); end

      # _@return_ — the name to use with {SanityCheck}, `:path_traversal` for a `PathTraversal`
      sig { returns(Symbol) }
      def kind; end

      # _@return_ — the name to use with {SanityCheck}, `:path_traversal` for `PathTraversal`
      sig { returns(Symbol) }
      def self.kind; end

      # _@return_ — whether it can harm the reader, or the code which extracts the files
      sig { returns(T::Boolean) }
      def self.harmful?; end

      # _@return_ — the settings which can be adjusted with {SanityCheck}. They get passed to `detect` too
      sig { returns(T::Hash[T.untyped, T.untyped]) }
      def self.default_settings; end

      # sord omit - no YARD type given for "entries:", using untyped
      # sord omit - no YARD return type given, using untyped
      # Finds the anomalies of this kind and yields them one by one, so that the caller can stop at the first one.
      # 
      # What there is to know about the archive gets passed as keyword arguments, and a subclass picks the ones it needs. This
      # implementation is for subclasses which look at one entry at a time, they only need to provide `problem_with`
      sig { params(entries: T.untyped, blk: T.proc.params(anomaly: Anomaly).void).returns(T.untyped) }
      def self.detect(entries:, &blk); end

      # sord omit - no YARD type given for "**facts", using untyped
      # Same as `detect`, but returns all of the anomalies
      sig { params(facts: T.untyped).returns(T::Array[Anomaly]) }
      def self.detect_all(**facts); end

      # Formats a filename for use in a message. What is not valid UTF-8 gets replaced with U+FFFD, so that the message can
      # be logged or stored. The length gets limited, since a filename can take up to 64 KB
      # 
      # _@param_ `filename`
      sig { params(filename: String).returns(String) }
      def self.quote(filename); end

      # sord omit - no YARD return type given, using untyped
      sig { returns(T.untyped) }
      def self.harmful!; end

      # sord omit - no YARD type given for "name", using untyped
      # sord omit - no YARD type given for "default:", using untyped
      # sord omit - no YARD return type given, using untyped
      sig { params(name: T.untyped, default: T.untyped).returns(T.untyped) }
      def self.setting(name, default:); end

      # _@return_ — what is wrong, and what the attack would be if there is one
      sig { returns(String) }
      attr_reader :message

      # _@return_ — the entry concerned, or nil if it is about the entire archive
      sig { returns(T.nilable(ZipKit::FileReader::ZipEntry)) }
      attr_reader :entry

      # Converts filenames so that they can be compared as paths
      module Paths
        NEEDS_NORMALIZATION = T.let(%r{\A/|//|(?:\A|/)\.\.?(?:/|\z)}, T.untyped)
        TOO_MANY_COMBINING_CHARACTERS = T.let(/\p{M}{31}/, T.untyped)
        IGNORED_BY_HFS = T.let(/[\u200C-\u200F\u202A-\u202E\u206A-\u206F\uFEFF]/, T.untyped)

        # sord omit - no YARD type given for "filename", using untyped
        # sord omit - no YARD return type given, using untyped
        # Makes everything inside of "dir" sort right after "dir", by having the separator sort before any other byte. That way
        # comparing the neighbors is enough to find out what is inside of what. Storing every ancestor of every path (like
        # PathSet does) is quadratic for "a/a/a/a/..." - and a filename has room for 32 thousand of those.
        # 
        # The filenames can be spelled differently if the checks for that have been disabled, so that gets evened out too.
        sig { params(filename: T.untyped).returns(T.untyped) }
        def sortable(filename); end

        # sord omit - no YARD type given for "filename", using untyped
        # sord omit - no YARD return type given, using untyped
        # Makes everything inside of "dir" sort right after "dir", by having the separator sort before any other byte. That way
        # comparing the neighbors is enough to find out what is inside of what. Storing every ancestor of every path (like
        # PathSet does) is quadratic for "a/a/a/a/..." - and a filename has room for 32 thousand of those.
        # 
        # The filenames can be spelled differently if the checks for that have been disabled, so that gets evened out too.
        sig { params(filename: T.untyped).returns(T.untyped) }
        def self.sortable(filename); end

        # sord omit - no YARD type given for "path", using untyped
        # sord omit - no YARD type given for "directory_path", using untyped
        # sord omit - no YARD return type given, using untyped
        # Tells whether a sortable path is inside of another
        sig { params(path: T.untyped, directory_path: T.untyped).returns(T.untyped) }
        def inside?(path, directory_path); end

        # sord omit - no YARD type given for "path", using untyped
        # sord omit - no YARD type given for "directory_path", using untyped
        # Tells whether a sortable path is inside of another
        sig { params(path: T.untyped, directory_path: T.untyped).returns(T::Boolean) }
        def self.inside?(path, directory_path); end

        # sord omit - no YARD return type given, using untyped
        # Finds the entries which can't all be unpacked: two with the same path, unless both are directories, and the ones which need
        # a file to be a directory.
        # 
        # _@param_ `entries`
        # 
        # _@param_ `paths` — the sortable path of every entry
        sig { params(entries: T::Array[ZipKit::FileReader::ZipEntry], paths: T::Array[String], blk: T.proc.params(first: ZipKit::FileReader::ZipEntry, second: ZipKit::FileReader::ZipEntry, second_is_inside: T::Boolean, later: ZipKit::FileReader::ZipEntry).void).returns(T.untyped) }
        def each_conflict(entries, paths, &blk); end

        # sord omit - no YARD return type given, using untyped
        # Finds the entries which can't all be unpacked: two with the same path, unless both are directories, and the ones which need
        # a file to be a directory.
        # 
        # _@param_ `entries`
        # 
        # _@param_ `paths` — the sortable path of every entry
        sig { params(entries: T::Array[ZipKit::FileReader::ZipEntry], paths: T::Array[String], blk: T.proc.params(first: ZipKit::FileReader::ZipEntry, second: ZipKit::FileReader::ZipEntry, second_is_inside: T::Boolean, later: ZipKit::FileReader::ZipEntry).void).returns(T.untyped) }
        def self.each_conflict(entries, paths, &blk); end

        # sord omit - no YARD type given for "entry", using untyped
        # sord omit - no YARD return type given, using untyped
        sig { params(entry: T.untyped).returns(T.untyped) }
        def named_as_directory?(entry); end

        # sord omit - no YARD type given for "entry", using untyped
        sig { params(entry: T.untyped).returns(T::Boolean) }
        def self.named_as_directory?(entry); end

        # sord omit - no YARD type given for "filename", using untyped
        # sord omit - no YARD return type given, using untyped
        # Gives the same String for filenames which macOS treats as the same. APFS compares them in NFD and with full case folding, HFS+ also
        # uses NFD but folds fewer characters. NTFS only has a table of uppercase characters, so this finds a bit more than it needs to there.
        sig { params(filename: T.untyped).returns(T.untyped) }
        def fold(filename); end

        # sord omit - no YARD type given for "filename", using untyped
        # sord omit - no YARD return type given, using untyped
        # Gives the same String for filenames which macOS treats as the same. APFS compares them in NFD and with full case folding, HFS+ also
        # uses NFD but folds fewer characters. NTFS only has a table of uppercase characters, so this finds a bit more than it needs to there.
        sig { params(filename: T.untyped).returns(T.untyped) }
        def self.fold(filename); end

        # sord omit - no YARD type given for "path", using untyped
        # sord omit - no YARD return type given, using untyped
        sig { params(path: T.untyped).returns(T.untyped) }
        def normalize(path); end

        # sord omit - no YARD type given for "path", using untyped
        # sord omit - no YARD return type given, using untyped
        sig { params(path: T.untyped).returns(T.untyped) }
        def self.normalize(path); end
      end

      # An entry which is a symlink. macOS applications have them, but if you do not expect any it is easier to refuse all of them
      # than to find out where each one leads.
      class Symlink < ZipKit::FileReader::Anomaly
        MAX_QUOTED_CHARACTERS = T.let(128, T.untyped)
        INVISIBLE_CHARACTERS = T.let(/[\u0080-\u009F\u2028\u2029\u202A-\u202E\u2066-\u2069\u200B\u2060\uFEFF]/, T.untyped)

        # sord omit - no YARD type given for "entry", using untyped
        # sord omit - no YARD return type given, using untyped
        sig { params(entry: T.untyped).returns(T.untyped) }
        def self.problem_with(entry); end
      end

      # An entry which declares sizes that are not possible
      class SpoofedSize < ZipKit::FileReader::Anomaly
        MAX_DEFLATE_RATIO = T.let(1032, T.untyped)
        MAX_QUOTED_CHARACTERS = T.let(128, T.untyped)
        INVISIBLE_CHARACTERS = T.let(/[\u0080-\u009F\u2028\u2029\u202A-\u202E\u2066-\u2069\u200B\u2060\uFEFF]/, T.untyped)

        # sord omit - no YARD type given for "entry", using untyped
        # sord omit - no YARD return type given, using untyped
        sig { params(entry: T.untyped).returns(T.untyped) }
        def self.problem_with(entry); end
      end

      # A filename which leads outside of the directory the archive gets unpacked to
      class PathTraversal < ZipKit::FileReader::Anomaly
        DRIVE_LETTER = T.let(/\A[A-Za-z]:/, T.untyped)
        HOME_DIRECTORY = T.let(%r{\A~(?:[^/]*/|(?:[a-z_][a-z0-9_-]*)?\z)}i, T.untyped)
        PARENT_COMPONENT = T.let(%r{(?:\A|[/\\])(\.[. ]+)(?=[/\\]|\z)}, T.untyped)
        OUTSIDE_PATH = T.let(%r{\A[/\\]|(?:\A|[/\\])\.\.(?:[/\\]|\z)}, T.untyped)
        PERCENT_ENCODED_SEPARATORS = T.let(/%(?:25)*(2e|2f|5c)/i, T.untyped)
        LOOKALIKES = T.let({
  "\u2024" => ".", "\uFE52" => ".", "\uFF0E" => ".",
  "\u2025" => "..", "\uFE30" => "..",
  "\u2026" => "...", "\uFE19" => "...",
  "\uFF0F" => "/", "\u2044" => "/", "\u2215" => "/", "\u29F8" => "/",
  "\uFE68" => "\\", "\uFF3C" => "\\", "\u2216" => "\\", "\u29F5" => "\\"
}.freeze, T.untyped)
        LOOKALIKE = T.let(Regexp.union(LOOKALIKES.keys).freeze, T.untyped)
        MAX_QUOTED_CHARACTERS = T.let(128, T.untyped)
        INVISIBLE_CHARACTERS = T.let(/[\u0080-\u009F\u2028\u2029\u202A-\u202E\u2066-\u2069\u200B\u2060\uFEFF]/, T.untyped)

        # sord omit - no YARD type given for "entry", using untyped
        # sord omit - no YARD return type given, using untyped
        sig { params(entry: T.untyped).returns(T.untyped) }
        def self.problem_with(entry); end

        # sord omit - no YARD type given for "name", using untyped
        # sord omit - no YARD return type given, using untyped
        sig { params(name: T.untyped).returns(T.untyped) }
        def self.problem_with_start(name); end

        # sord omit - no YARD type given for "name", using untyped
        # sord omit - no YARD return type given, using untyped
        sig { params(name: T.untyped).returns(T.untyped) }
        def self.problem_with_components(name); end

        # sord omit - no YARD type given for "name", using untyped
        # sord omit - no YARD return type given, using untyped
        # Neither of these means anything to a filesystem, but there is no honest reason to have them in an archive - and
        # filenames do get used in URLs, or converted to another encoding or form
        sig { params(name: T.untyped).returns(T.untyped) }
        def self.problem_in_disguise(name); end
      end

      # A symlink which does not lead to a file or directory in the same archive. Gets found by {ZipKit::FileReader::SymlinkResolver}, since that
      # requires reading from the archive.
      class UnsafeSymlink < ZipKit::FileReader::Anomaly
        MAX_QUOTED_CHARACTERS = T.let(128, T.untyped)
        INVISIBLE_CHARACTERS = T.let(/[\u0080-\u009F\u2028\u2029\u202A-\u202E\u2066-\u2069\u200B\u2060\uFEFF]/, T.untyped)

        # sord omit - no YARD type given for "entry", using untyped
        # sord omit - no YARD type given for "problem", using untyped
        # sord omit - no YARD return type given, using untyped
        sig { params(entry: T.untyped, problem: T.untyped).returns(T.untyped) }
        def self.for(entry, problem); end
      end

      # A filename which is empty, or disguises itself
      class UnsafeFilename < ZipKit::FileReader::Anomaly
        CONTROL_CHARACTERS = T.let(/[\x00-\x1F\x7F]/, T.untyped)
        UNICODE_CONTROL_CHARACTERS = T.let(/[\u0080-\u009F\u2028\u2029]/, T.untyped)
        BIDI_CONTROLS = T.let(/[\u202A-\u202E\u2066-\u2069]/, T.untyped)
        MAX_QUOTED_CHARACTERS = T.let(128, T.untyped)
        INVISIBLE_CHARACTERS = T.let(/[\u0080-\u009F\u2028\u2029\u202A-\u202E\u2066-\u2069\u200B\u2060\uFEFF]/, T.untyped)

        # sord omit - no YARD type given for "entry", using untyped
        # sord omit - no YARD return type given, using untyped
        sig { params(entry: T.untyped).returns(T.untyped) }
        def self.problem_with(entry); end

        # sord omit - no YARD type given for "name", using untyped
        # sord omit - no YARD return type given, using untyped
        sig { params(name: T.untyped).returns(T.untyped) }
        def self.problem_with_bytes(name); end

        # sord omit - no YARD type given for "name", using untyped
        # sord omit - no YARD return type given, using untyped
        sig { params(name: T.untyped).returns(T.untyped) }
        def self.problem_with_characters(name); end
      end

      # An entry, or an entire archive, which expands to way more data than one would expect given its size
      class CompressionBomb < ZipKit::FileReader::Anomaly
        MAX_QUOTED_CHARACTERS = T.let(128, T.untyped)
        INVISIBLE_CHARACTERS = T.let(/[\u0080-\u009F\u2028\u2029\u202A-\u202E\u2066-\u2069\u200B\u2060\uFEFF]/, T.untyped)

        # sord omit - no YARD type given for "entries:", using untyped
        # sord omit - no YARD return type given, using untyped
        # _@param_ `max_ratio` — how many times larger the uncompressed data may be
        # 
        # _@param_ `threshold` — do not look at the ratio if there are fewer uncompressed bytes than this
        sig do
          params(
            entries: T.untyped,
            max_ratio: T.nilable(Numeric),
            threshold: T.nilable(Integer),
            blk: T.proc.params(anomaly: Anomaly).void
          ).returns(T.untyped)
        end
        def self.detect(entries:, max_ratio:, threshold:, &blk); end
      end

      # More entries than we are prepared to read
      class TooManyEntries < ZipKit::FileReader::Anomaly
        MAX_QUOTED_CHARACTERS = T.let(128, T.untyped)
        INVISIBLE_CHARACTERS = T.let(/[\u0080-\u009F\u2028\u2029\u202A-\u202E\u2066-\u2069\u200B\u2060\uFEFF]/, T.untyped)

        # sord omit - no YARD type given for "num_entries:", using untyped
        # sord omit - no YARD type given for "limit:", using untyped
        # sord omit - no YARD return type given, using untyped
        sig { params(num_entries: T.untyped, limit: T.untyped, blk: T.proc.params(anomaly: Anomaly).void).returns(T.untyped) }
        def self.detect(num_entries:, limit:, &blk); end
      end

      # Entries which overwrite each other on macOS and Windows, but not on Linux: their paths only differ in case, in how the characters
      # are composed, or in characters the filesystem ignores. If they also conflict elsewhere it is a {ConflictingPaths}.
      # 
      # Directories do not count. "Docs/a" and "docs/b" end up in the same directory, and nothing gets lost.
      class CasefoldConflict < ZipKit::FileReader::Anomaly
        Paths = T.let(ZipKit::FileReader::Anomaly::Paths, T.untyped)
        MAX_QUOTED_CHARACTERS = T.let(128, T.untyped)
        INVISIBLE_CHARACTERS = T.let(/[\u0080-\u009F\u2028\u2029\u202A-\u202E\u2066-\u2069\u200B\u2060\uFEFF]/, T.untyped)

        # sord omit - no YARD type given for "entries:", using untyped
        # sord omit - no YARD return type given, using untyped
        sig { params(entries: T.untyped, blk: T.proc.params(anomaly: Anomaly).void).returns(T.untyped) }
        def self.detect(entries:, &blk); end

        # sord omit - no YARD type given for "first", using untyped
        # sord omit - no YARD type given for "second", using untyped
        # sord omit - no YARD type given for "second_is_inside", using untyped
        sig { params(first: T.untyped, second: T.untyped, second_is_inside: T.untyped).returns(T::Boolean) }
        def self.conflict_everywhere?(first, second, second_is_inside); end

        # sord omit - no YARD type given for "first", using untyped
        # sord omit - no YARD type given for "second", using untyped
        # sord omit - no YARD type given for "second_is_inside", using untyped
        # sord omit - no YARD return type given, using untyped
        sig { params(first: T.untyped, second: T.untyped, second_is_inside: T.untyped).returns(T.untyped) }
        def self.describe(first, second, second_is_inside); end
      end

      # An entry with contents which do not match the CRC32 in the archive
      class ChecksumMismatch < ZipKit::FileReader::Anomaly
        MAX_QUOTED_CHARACTERS = T.let(128, T.untyped)
        INVISIBLE_CHARACTERS = T.let(/[\u0080-\u009F\u2028\u2029\u202A-\u202E\u2066-\u2069\u200B\u2060\uFEFF]/, T.untyped)

        # sord omit - no YARD type given for "entry:", using untyped
        # sord omit - no YARD return type given, using untyped
        # _@param_ `actual_crc32` — the CRC32 of what we have extracted
        sig { params(entry: T.untyped, actual_crc32: Integer, blk: T.proc.params(anomaly: Anomaly).void).returns(T.untyped) }
        def self.detect(entry:, actual_crc32:, &blk); end
      end

      # Entries which can't all be unpacked: the same file twice, or a file where a directory needs to be.
      # 
      # The same directory more than once is fine. Creating a directory is idempotent and there is no content to disagree
      # about - and tools which merge archives (JARs, for instance) produce these a lot.
      class ConflictingPaths < ZipKit::FileReader::Anomaly
        Paths = T.let(ZipKit::FileReader::Anomaly::Paths, T.untyped)
        MAX_QUOTED_CHARACTERS = T.let(128, T.untyped)
        INVISIBLE_CHARACTERS = T.let(/[\u0080-\u009F\u2028\u2029\u202A-\u202E\u2066-\u2069\u200B\u2060\uFEFF]/, T.untyped)

        # sord omit - no YARD type given for "entries:", using untyped
        # sord omit - no YARD return type given, using untyped
        sig { params(entries: T.untyped, blk: T.proc.params(anomaly: Anomaly).void).returns(T.untyped) }
        def self.detect(entries:, &blk); end

        # sord omit - no YARD type given for "first", using untyped
        # sord omit - no YARD type given for "second", using untyped
        # sord omit - no YARD return type given, using untyped
        sig { params(first: T.untyped, second: T.untyped).returns(T.untyped) }
        def self.describe_same_path(first, second); end

        # sord omit - no YARD type given for "file", using untyped
        # sord omit - no YARD type given for "nested", using untyped
        # sord omit - no YARD return type given, using untyped
        sig { params(file: T.untyped, nested: T.untyped).returns(T.untyped) }
        def self.describe_file_as_directory(file, nested); end
      end

      # An entry which gets listed, but which we can't extract
      class UnsupportedEntry < ZipKit::FileReader::Anomaly
        MAX_QUOTED_CHARACTERS = T.let(128, T.untyped)
        INVISIBLE_CHARACTERS = T.let(/[\u0080-\u009F\u2028\u2029\u202A-\u202E\u2066-\u2069\u200B\u2060\uFEFF]/, T.untyped)

        # sord omit - no YARD type given for "entry", using untyped
        # sord omit - no YARD return type given, using untyped
        sig { params(entry: T.untyped).returns(T.untyped) }
        def self.problem_with(entry); end
      end

      # An entry which is a directory according to its attributes and a file according to its filename, or the other way
      # around. We go by the filename.
      class EntryTypeMismatch < ZipKit::FileReader::Anomaly
        MAX_QUOTED_CHARACTERS = T.let(128, T.untyped)
        INVISIBLE_CHARACTERS = T.let(/[\u0080-\u009F\u2028\u2029\u202A-\u202E\u2066-\u2069\u200B\u2060\uFEFF]/, T.untyped)

        # sord omit - no YARD type given for "entry", using untyped
        # sord omit - no YARD return type given, using untyped
        sig { params(entry: T.untyped).returns(T.untyped) }
        def self.problem_with(entry); end
      end

      # Reading straight ahead has stopped somewhere else than at the central directory. The archive is truncated, or one of its
      # entries is - {ZipKit::Streamer#rollback!} leaves those behind when writing a file fails. Without the central directory we
      # can't tell where the next entry starts, so everything after that point is lost.
      class IncompleteRecovery < ZipKit::FileReader::Anomaly
        END_OF_ENTRIES = T.let([0x02014b50, 0x06064b50, 0x06054b50].map { |signature| [signature].pack("V").freeze }.freeze, T.untyped)
        MAX_QUOTED_CHARACTERS = T.let(128, T.untyped)
        INVISIBLE_CHARACTERS = T.let(/[\u0080-\u009F\u2028\u2029\u202A-\u202E\u2066-\u2069\u200B\u2060\uFEFF]/, T.untyped)

        # sord omit - no YARD type given for "entries:", using untyped
        # sord omit - no YARD return type given, using untyped
        # _@param_ `stopped_at` — the offset where we have expected another entry
        # 
        # _@param_ `following_signature` — the 4 bytes at that offset
        sig do
          params(
            entries: T.untyped,
            stopped_at: Integer,
            following_signature: T.nilable(String),
            blk: T.proc.params(anomaly: Anomaly).void
          ).returns(T.untyped)
        end
        def self.detect(entries:, stopped_at:, following_signature:, &blk); end
      end

      # Entries which share bytes with one another, or with the central directory
      class OverlappingEntries < ZipKit::FileReader::Anomaly
        MIN_LOCAL_HEADER_SIZE = T.let(30, T.untyped)
        MAX_QUOTED_CHARACTERS = T.let(128, T.untyped)
        INVISIBLE_CHARACTERS = T.let(/[\u0080-\u009F\u2028\u2029\u202A-\u202E\u2066-\u2069\u200B\u2060\uFEFF]/, T.untyped)

        # sord omit - no YARD type given for "entries:", using untyped
        # sord omit - no YARD return type given, using untyped
        # Until the local header of an entry has been read we do not know where the data starts, but we do know the
        # least amount of space it takes. That already gives away most of the overlaps.
        # 
        # _@param_ `central_directory_location` — the offset of the central directory, if it is known
        sig { params(entries: T.untyped, central_directory_location: T.nilable(Integer), blk: T.proc.params(anomaly: Anomaly).void).returns(T.untyped) }
        def self.detect(entries:, central_directory_location: nil, &blk); end

        # _@param_ `entry`
        # 
        # _@return_ — the offset right after the data of the entry, as far as we can tell
        sig { params(entry: ZipKit::FileReader::ZipEntry).returns(Integer) }
        def self.end_of(entry); end

        # sord omit - no YARD type given for "entry", using untyped
        # sord omit - no YARD type given for "central_directory_location", using untyped
        # sord omit - no YARD return type given, using untyped
        sig { params(entry: T.untyped, central_directory_location: T.untyped).returns(T.untyped) }
        def self.overlap_with_central_directory(entry, central_directory_location); end

        # sord omit - no YARD type given for "entry", using untyped
        # sord omit - no YARD type given for "preceding", using untyped
        # sord omit - no YARD return type given, using untyped
        sig { params(entry: T.untyped, preceding: T.untyped).returns(T.untyped) }
        def self.overlap_with_entry(entry, preceding); end
      end

      # More entries than there is space for in the central directory
      class SpoofedEntryCount < ZipKit::FileReader::Anomaly
        MIN_ENTRY_SIZE = T.let(46, T.untyped)
        MAX_QUOTED_CHARACTERS = T.let(128, T.untyped)
        INVISIBLE_CHARACTERS = T.let(/[\u0080-\u009F\u2028\u2029\u202A-\u202E\u2066-\u2069\u200B\u2060\uFEFF]/, T.untyped)

        # sord omit - no YARD type given for "num_entries:", using untyped
        # sord omit - no YARD return type given, using untyped
        # _@param_ `central_directory_space` — how many bytes there are between the start of the central directory and the EOCD
        sig { params(num_entries: T.untyped, central_directory_space: Integer, blk: T.proc.params(anomaly: Anomaly).void).returns(T.untyped) }
        def self.detect(num_entries:, central_directory_space:, &blk); end
      end

      # A filename which refers to something else on Windows. These are common in honest archives made elsewhere.
      class UnportableFilename < ZipKit::FileReader::Anomaly
        DEVICE = T.let(%r{(?:\A|/)((?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9]|CONIN\$|CONOUT\$) *)(?:[.:/]|\z)}i, T.untyped)
        TRAILING_DOT_OR_SPACE = T.let(%r{(?:[^/. ][. ]+|(?:\A|/) +)(?:/|\z)}, T.untyped)
        MAX_QUOTED_CHARACTERS = T.let(128, T.untyped)
        INVISIBLE_CHARACTERS = T.let(/[\u0080-\u009F\u2028\u2029\u202A-\u202E\u2066-\u2069\u200B\u2060\uFEFF]/, T.untyped)

        # sord omit - no YARD type given for "entry", using untyped
        # sord omit - no YARD return type given, using untyped
        sig { params(entry: T.untyped).returns(T.untyped) }
        def self.problem_with(entry); end
      end

      # The Zip64 end of central directory record says something else than the standard one. We always use the Zip64 one.
      class Zip64EOCDMismatch < ZipKit::FileReader::Anomaly
        FIELDS = T.let({
  "number of entries" => 0xFFFF,
  "central directory offset" => 0xFFFFFFFF,
  "central directory size" => 0xFFFFFFFF
}.freeze, T.untyped)
        MAX_QUOTED_CHARACTERS = T.let(128, T.untyped)
        INVISIBLE_CHARACTERS = T.let(/[\u0080-\u009F\u2028\u2029\u202A-\u202E\u2066-\u2069\u200B\u2060\uFEFF]/, T.untyped)

        # sord omit - no YARD return type given, using untyped
        # _@param_ `standard_eocd_values` — number of entries, offset and size from the standard EOCD record
        # 
        # _@param_ `zip64_eocd_values` — same, but from the Zip64 one
        sig { params(standard_eocd_values: T.nilable(T::Array[Integer]), zip64_eocd_values: T.nilable(T::Array[Integer]), blk: T.proc.params(anomaly: Anomaly).void).returns(T.untyped) }
        def self.detect(standard_eocd_values:, zip64_eocd_values:, &blk); end
      end

      # A filename with a zero-width space, a word joiner or a byte order mark. The zero-width joiner and non-joiner do not
      # count, since emoji and quite a few languages need them.
      class InvisibleCharacters < ZipKit::FileReader::Anomaly
        ZERO_WIDTH_CHARACTERS = T.let(/[\u200B\u2060\uFEFF]/, T.untyped)
        MAX_QUOTED_CHARACTERS = T.let(128, T.untyped)
        INVISIBLE_CHARACTERS = T.let(/[\u0080-\u009F\u2028\u2029\u202A-\u202E\u2066-\u2069\u200B\u2060\uFEFF]/, T.untyped)

        # sord omit - no YARD type given for "entry", using untyped
        # sord omit - no YARD return type given, using untyped
        sig { params(entry: T.untyped).returns(T.untyped) }
        def self.problem_with(entry); end
      end

      # A filename with a backslash, which some programs on Windows write instead of a slash. If it leads outside of the
      # directory the archive gets unpacked to it is a {PathTraversal}.
      class BackslashInFilename < ZipKit::FileReader::Anomaly
        MAX_QUOTED_CHARACTERS = T.let(128, T.untyped)
        INVISIBLE_CHARACTERS = T.let(/[\u0080-\u009F\u2028\u2029\u202A-\u202E\u2066-\u2069\u200B\u2060\uFEFF]/, T.untyped)

        # sord omit - no YARD type given for "entry", using untyped
        # sord omit - no YARD return type given, using untyped
        sig { params(entry: T.untyped).returns(T.untyped) }
        def self.problem_with(entry); end
      end

      # A local header which says something else than the central directory entry. We only use the latter.
      class LocalHeaderMismatch < ZipKit::FileReader::Anomaly
        MAX_QUOTED_CHARACTERS = T.let(128, T.untyped)
        INVISIBLE_CHARACTERS = T.let(/[\u0080-\u009F\u2028\u2029\u202A-\u202E\u2066-\u2069\u200B\u2060\uFEFF]/, T.untyped)

        # sord omit - no YARD return type given, using untyped
        # _@param_ `entry` — what is in the central directory
        # 
        # _@param_ `local_header` — what is in the local header
        sig { params(entry: ZipKit::FileReader::ZipEntry, local_header: ZipKit::FileReader::ZipEntry, blk: T.proc.params(anomaly: Anomaly).void).returns(T.untyped) }
        def self.detect(entry:, local_header:, &blk); end
      end

      # Several places which look like an end of central directory record
      class MultipleEOCDRecords < ZipKit::FileReader::Anomaly
        MAX_QUOTED_CHARACTERS = T.let(128, T.untyped)
        INVISIBLE_CHARACTERS = T.let(/[\u0080-\u009F\u2028\u2029\u202A-\u202E\u2066-\u2069\u200B\u2060\uFEFF]/, T.untyped)

        # sord omit - no YARD return type given, using untyped
        # _@param_ `eocd_offsets` — the offsets of everything which looks like an EOCD record
        sig { params(eocd_offsets: T::Array[Integer], blk: T.proc.params(anomaly: Anomaly).void).returns(T.untyped) }
        def self.detect(eocd_offsets:, &blk); end
      end

      # More end of central directory records than we are prepared to examine. Normally the comment of each one has to reach exactly to
      # the end of the archive, so this does not happen by accident. If none of them does we count every signature after the start of
      # the central directory.
      class TooManyEOCDRecords < ZipKit::FileReader::Anomaly
        MAX_QUOTED_CHARACTERS = T.let(128, T.untyped)
        INVISIBLE_CHARACTERS = T.let(/[\u0080-\u009F\u2028\u2029\u202A-\u202E\u2066-\u2069\u200B\u2060\uFEFF]/, T.untyped)

        # sord omit - no YARD return type given, using untyped
        # _@param_ `eocd_offsets` — the offsets of everything which looks like an EOCD record
        # 
        # _@param_ `max_eocd_candidates` — how many of them we examine
        sig { params(eocd_offsets: T::Array[Integer], max_eocd_candidates: Integer, blk: T.proc.params(anomaly: Anomaly).void).returns(T.untyped) }
        def self.detect(eocd_offsets:, max_eocd_candidates:, &blk); end
      end

      # An entry with a different filename in its Info-ZIP Unicode path extra field, which we do not use
      class UnicodePathMismatch < ZipKit::FileReader::Anomaly
        MAX_QUOTED_CHARACTERS = T.let(128, T.untyped)
        INVISIBLE_CHARACTERS = T.let(/[\u0080-\u009F\u2028\u2029\u202A-\u202E\u2066-\u2069\u200B\u2060\uFEFF]/, T.untyped)

        # sord omit - no YARD type given for "entry", using untyped
        # sord omit - no YARD return type given, using untyped
        sig { params(entry: T.untyped).returns(T.untyped) }
        def self.problem_with(entry); end
      end

      # An entry which gets written to wherever a symlink points, instead of where its filename says. That is the case for "link/f" if
      # "link" is a symlink, and for another entry called "link". On macOS and Windows "LINK/f" does the same.
      class WriteThroughSymlink < ZipKit::FileReader::Anomaly
        Paths = T.let(ZipKit::FileReader::Anomaly::Paths, T.untyped)
        MAX_QUOTED_CHARACTERS = T.let(128, T.untyped)
        INVISIBLE_CHARACTERS = T.let(/[\u0080-\u009F\u2028\u2029\u202A-\u202E\u2066-\u2069\u200B\u2060\uFEFF]/, T.untyped)

        # sord omit - no YARD type given for "entries:", using untyped
        # sord omit - no YARD return type given, using untyped
        sig { params(entries: T.untyped, blk: T.proc.params(anomaly: Anomaly).void).returns(T.untyped) }
        def self.detect(entries:, &blk); end
      end

      # Data after the end of the deflate stream of an entry, which we do not unpack
      class ExcessCompressedData < ZipKit::FileReader::Anomaly
        MAX_QUOTED_CHARACTERS = T.let(128, T.untyped)
        INVISIBLE_CHARACTERS = T.let(/[\u0080-\u009F\u2028\u2029\u202A-\u202E\u2066-\u2069\u200B\u2060\uFEFF]/, T.untyped)

        # sord omit - no YARD type given for "entry:", using untyped
        # sord omit - no YARD return type given, using untyped
        # _@param_ `actual_compressed_size` — where the deflate stream has ended
        sig { params(entry: T.untyped, actual_compressed_size: Integer, blk: T.proc.params(anomaly: Anomaly).void).returns(T.untyped) }
        def self.detect(entry:, actual_compressed_size:, &blk); end
      end

      # A directory which has data. Programs create the directory and ignore the data, so nobody gets to see it.
      class DirectoryWithContents < ZipKit::FileReader::Anomaly
        MAX_QUOTED_CHARACTERS = T.let(128, T.untyped)
        INVISIBLE_CHARACTERS = T.let(/[\u0080-\u009F\u2028\u2029\u202A-\u202E\u2066-\u2069\u200B\u2060\uFEFF]/, T.untyped)

        # sord omit - no YARD type given for "entry", using untyped
        # sord omit - no YARD return type given, using untyped
        sig { params(entry: T.untyped).returns(T.untyped) }
        def self.problem_with(entry); end
      end

      # There is no local header where the central directory says it is, or it is damaged. Without it we do not know where the data of
      # the entry starts, so if this does not raise the entry gets listed but can't be extracted.
      class UnreadableLocalHeader < ZipKit::FileReader::Anomaly
        MAX_QUOTED_CHARACTERS = T.let(128, T.untyped)
        INVISIBLE_CHARACTERS = T.let(/[\u0080-\u009F\u2028\u2029\u202A-\u202E\u2066-\u2069\u200B\u2060\uFEFF]/, T.untyped)

        # sord omit - no YARD type given for "entry:", using untyped
        # sord omit - no YARD return type given, using untyped
        # _@param_ `error` — what went wrong when reading the local header
        sig { params(entry: T.untyped, error: StandardError, blk: T.proc.params(anomaly: Anomaly).void).returns(T.untyped) }
        def self.detect(entry:, error:, &blk); end
      end

      # An archive which says that it is empty, but has another end of central directory record which leads to files. An empty record only takes
      # 22 bytes, and appending one is enough to make all of the files disappear. We do not return those files, so they can't harm us.
      class HiddenCentralDirectory < ZipKit::FileReader::Anomaly
        MAX_QUOTED_CHARACTERS = T.let(128, T.untyped)
        INVISIBLE_CHARACTERS = T.let(/[\u0080-\u009F\u2028\u2029\u202A-\u202E\u2066-\u2069\u200B\u2060\uFEFF]/, T.untyped)

        # sord omit - no YARD return type given, using untyped
        # _@param_ `hidden_eocd_offset` — the offset of the EOCD record which leads to files, if there is one
        sig { params(hidden_eocd_offset: T.nilable(Integer), blk: T.proc.params(anomaly: Anomaly).void).returns(T.untyped) }
        def self.detect(hidden_eocd_offset:, &blk); end
      end

      # A filename with path components which do not lead anywhere, like "./a" or "a//b"
      class RedundantPathComponent < ZipKit::FileReader::Anomaly
        CURRENT_DIRECTORY_COMPONENT = T.let(%r{(?:\A|/)\.(?=/|\z)}, T.untyped)
        MAX_QUOTED_CHARACTERS = T.let(128, T.untyped)
        INVISIBLE_CHARACTERS = T.let(/[\u0080-\u009F\u2028\u2029\u202A-\u202E\u2066-\u2069\u200B\u2060\uFEFF]/, T.untyped)

        # sord omit - no YARD type given for "entry", using untyped
        # sord omit - no YARD return type given, using untyped
        sig { params(entry: T.untyped).returns(T.untyped) }
        def self.problem_with(entry); end
      end

      # A second central directory, complete with entries which are in the archive. The central directory of an archive
      # which is stored inside of this one does not count, since its entries do not lead anywhere.
      class PlantedCentralDirectory < ZipKit::FileReader::Anomaly
        MAX_QUOTED_CHARACTERS = T.let(128, T.untyped)
        INVISIBLE_CHARACTERS = T.let(/[\u0080-\u009F\u2028\u2029\u202A-\u202E\u2066-\u2069\u200B\u2060\uFEFF]/, T.untyped)

        # sord omit - no YARD return type given, using untyped
        # _@param_ `central_directory_location` — where the archive says it is, and what we have read
        # 
        # _@param_ `second_central_directory_location` — where the other one is
        sig { params(central_directory_location: Integer, second_central_directory_location: T.nilable(Integer), blk: T.proc.params(anomaly: Anomaly).void).returns(T.untyped) }
        def self.detect(central_directory_location:, second_central_directory_location:, &blk); end
      end

      # A filename which is neither ASCII nor UTF-8. Whether it has been flagged as UTF-8 does not matter, since archives made on
      # macOS do not have the flag.
      class UnknownFilenameEncoding < ZipKit::FileReader::Anomaly
        UTF8_FLAG = T.let(0x0800, T.untyped)
        MAX_QUOTED_CHARACTERS = T.let(128, T.untyped)
        INVISIBLE_CHARACTERS = T.let(/[\u0080-\u009F\u2028\u2029\u202A-\u202E\u2066-\u2069\u200B\u2060\uFEFF]/, T.untyped)

        # sord omit - no YARD type given for "entry", using untyped
        # sord omit - no YARD return type given, using untyped
        sig { params(entry: T.untyped).returns(T.untyped) }
        def self.problem_with(entry); end
      end

      # The archive does not end where its end of central directory record says it does. Something got appended to the archive (padding,
      # or the boundary of a multipart upload), the size of the comment is wrong, or the last bytes of the record are missing.
      class EOCDCommentSizeMismatch < ZipKit::FileReader::Anomaly
        MAX_QUOTED_CHARACTERS = T.let(128, T.untyped)
        INVISIBLE_CHARACTERS = T.let(/[\u0080-\u009F\u2028\u2029\u202A-\u202E\u2066-\u2069\u200B\u2060\uFEFF]/, T.untyped)

        # sord omit - no YARD return type given, using untyped
        # _@param_ `declared_comment_size` — nil if the record is cut short before the comment size
        # 
        # _@param_ `actual_comment_size` — how many bytes there are after the record, negative if the record is cut short
        sig { params(declared_comment_size: T.nilable(Integer), actual_comment_size: Integer, blk: T.proc.params(anomaly: Anomaly).void).returns(T.untyped) }
        def self.detect(declared_comment_size:, actual_comment_size:, &blk); end
      end

      # An entry which inflates to less data than it declares. We stop inflating once there is more than it declares.
      class UncompressedSizeMismatch < ZipKit::FileReader::Anomaly
        MAX_QUOTED_CHARACTERS = T.let(128, T.untyped)
        INVISIBLE_CHARACTERS = T.let(/[\u0080-\u009F\u2028\u2029\u202A-\u202E\u2066-\u2069\u200B\u2060\uFEFF]/, T.untyped)

        # sord omit - no YARD type given for "entry:", using untyped
        # sord omit - no YARD return type given, using untyped
        # _@param_ `actual_uncompressed_size` — how many bytes we have extracted
        sig { params(entry: T.untyped, actual_uncompressed_size: Integer, blk: T.proc.params(anomaly: Anomaly).void).returns(T.untyped) }
        def self.detect(entry:, actual_uncompressed_size:, &blk); end
      end

      # More uncompressed data than we are prepared to unpack
      class ExcessiveUncompressedSize < ZipKit::FileReader::Anomaly
        MAX_QUOTED_CHARACTERS = T.let(128, T.untyped)
        INVISIBLE_CHARACTERS = T.let(/[\u0080-\u009F\u2028\u2029\u202A-\u202E\u2066-\u2069\u200B\u2060\uFEFF]/, T.untyped)

        # sord omit - no YARD type given for "entries:", using untyped
        # sord omit - no YARD type given for "limit:", using untyped
        # sord omit - no YARD return type given, using untyped
        sig { params(entries: T.untyped, limit: T.untyped, blk: T.proc.params(anomaly: Anomaly).void).returns(T.untyped) }
        def self.detect(entries:, limit:, &blk); end
      end

      # A central directory which is larger than what we are prepared to read into memory
      class OversizedCentralDirectory < ZipKit::FileReader::Anomaly
        MAX_QUOTED_CHARACTERS = T.let(128, T.untyped)
        INVISIBLE_CHARACTERS = T.let(/[\u0080-\u009F\u2028\u2029\u202A-\u202E\u2066-\u2069\u200B\u2060\uFEFF]/, T.untyped)

        # sord omit - no YARD type given for "central_directory_size:", using untyped
        # sord omit - no YARD type given for "limit:", using untyped
        # sord omit - no YARD return type given, using untyped
        sig { params(central_directory_size: T.untyped, limit: T.untyped, blk: T.proc.params(anomaly: Anomaly).void).returns(T.untyped) }
        def self.detect(central_directory_size:, limit:, &blk); end
      end

      # Several end of central directory records, each one leading to a central directory of its own. An archive can legitimately
      # contain something which merely resembles such a record, for example when it has another archive stored
      # inside - see {MultipleEOCDRecords}. But if several of them lead somewhere it can't be an accident.
      class CompetingCentralDirectories < ZipKit::FileReader::Anomaly
        MAX_QUOTED_CHARACTERS = T.let(128, T.untyped)
        INVISIBLE_CHARACTERS = T.let(/[\u0080-\u009F\u2028\u2029\u202A-\u202E\u2066-\u2069\u200B\u2060\uFEFF]/, T.untyped)

        # sord omit - no YARD return type given, using untyped
        # _@param_ `usable_eocd_offsets` — the offsets of the EOCD records which lead to a central directory
        sig { params(usable_eocd_offsets: T::Array[Integer], blk: T.proc.params(anomaly: Anomaly).void).returns(T.untyped) }
        def self.detect(usable_eocd_offsets:, &blk); end
      end

      # A central directory with more entries than the archive declares. Some programs only store the lower 16 bits of the entry
      # count if there are more than 65535 entries.
      class ExcessCentralDirectoryEntries < ZipKit::FileReader::Anomaly
        SIGNATURE = T.let([0x02014b50].pack("V").freeze, T.untyped)
        MAX_QUOTED_CHARACTERS = T.let(128, T.untyped)
        INVISIBLE_CHARACTERS = T.let(/[\u0080-\u009F\u2028\u2029\u202A-\u202E\u2066-\u2069\u200B\u2060\uFEFF]/, T.untyped)

        # sord omit - no YARD type given for "num_entries:", using untyped
        # sord omit - no YARD return type given, using untyped
        # _@param_ `following_signature` — the 4 bytes which follow the last of the central directory entries
        sig { params(num_entries: T.untyped, following_signature: T.nilable(String), blk: T.proc.params(anomaly: Anomaly).void).returns(T.untyped) }
        def self.detect(num_entries:, following_signature:, &blk); end
      end
    end

    # What {ZipKit::FileReader} has found in an archive: the entries, and everything which is odd about it.
    # 
    #     archive = FileReader.read_zip_structure(io: f)
    #     archive.anomalies.each { |anomaly| logger.info { anomaly.message } }
    #     archive.select(&:file?).each { |entry| ... }
    # 
    # It is Enumerable, and can be used like the Array of entries in most of the places where one is expected.
    class Archive
      include Enumerable

      # _@param_ `entries`
      # 
      # _@param_ `anomalies`
      sig { params(entries: T::Array[ZipKit::FileReader::ZipEntry], anomalies: T::Array[ZipKit::FileReader::Anomaly]).void }
      def initialize(entries, anomalies); end

      sig { params(blk: T.proc.params(entry: ZipKit::FileReader::ZipEntry).void).returns(T.any(T::Enumerator[T.untyped], T.self_type)) }
      def each(&blk); end

      # sord omit - no YARD type given for "*index", using untyped
      # sord omit - no YARD return type given, using untyped
      # Same as `Array#[]`
      sig { params(index: T.untyped).returns(T.untyped) }
      def [](*index); end

      # sord omit - no YARD type given for "*n", using untyped
      # sord omit - no YARD return type given, using untyped
      # Same as `Array#last`
      sig { params(n: T.untyped).returns(T.untyped) }
      def last(*n); end

      # _@return_ — the number of entries
      sig { returns(Integer) }
      def length; end

      # _@return_ — whether there are no entries
      sig { returns(T::Boolean) }
      def empty?; end

      # Permits `first, second = archive` and `other_entries + archive`
      sig { returns(T::Array[ZipKit::FileReader::ZipEntry]) }
      def to_ary; end

      # sord omit - no YARD return type given, using untyped
      # An archive can have a lot of entries, and all of them would end up in the messages of a NoMethodError
      sig { returns(T.untyped) }
      def inspect; end

      # _@return_ — the entries, in the order they are listed in the archive
      sig { returns(T::Array[ZipKit::FileReader::ZipEntry]) }
      attr_reader :entries

      # _@return_ — what is odd about the archive but did not make the reader raise, see
      # {ZipKit::FileReader::SanityCheck}. At most 100 of every kind.
      sig { returns(T::Array[ZipKit::FileReader::Anomaly]) }
      attr_reader :anomalies
    end

    # Decides what {ZipKit::FileReader} does about every kind of {ZipKit::FileReader::Anomaly}: raise, record it in
    # {ZipKit::FileReader::Archive#anomalies}, or not even look for it. Start with one of the stock ones and adjust it:
    # 
    #     UPLOADS = FileReader::SanityCheck.default
    #       .raise_on(:too_many_entries, limit: 10_000)
    #       .raise_on(:excessive_uncompressed_size, limit: 5 * 1024**3)
    #       .record(:unknown_filename_encoding)
    #       .ignore(:casefold_conflict, :unportable_filename)
    # 
    #     FileReader.read_zip_structure(io: f, validate: UPLOADS)
    # 
    # What you do not mention stays as it was. A SanityCheck never changes, every method returns a new one - so it is safe to
    # keep in a constant, and there is no way to turn off a check for everybody by accident.
    # 
    # If you do not need to adjust anything, `validate:` takes these too:
    # 
    # * `:raise` - same as {.default}
    # * `:record` - same as {.record_all}
    # * `:VERY_DANGEROUSLY_IGNORE` - same as {.very_dangerously_ignore_all}
    # 
    # ## Anomalies which raise by default
    # 
    # * `:overlapping_entries` - entries share bytes with each other or with the central directory
    # * `:compression_bomb` - an entry or the archive expands to more than `max_ratio` times its size (200). Only looks at
    #    what is larger than `threshold` bytes (100 MB), since small files which compress extremely well are common and harmless
    # * `:excessive_uncompressed_size` - all the entries take more than `limit` bytes. There is no limit by default, set it to the
    #    amount of storage you are prepared to spend
    # * `:too_many_entries` - more than `limit` entries (500 thousand)
    # * `:oversized_central_directory` - a central directory of more than `limit` bytes (128 MB). It gets read into memory in one go
    # * `:spoofed_entry_count` - more entries than the central directory has room for
    # * `:spoofed_size` - an entry declares sizes which are not possible
    # * `:uncompressed_size_mismatch` - an entry inflates to more or less than it declares
    # * `:checksum_mismatch` - the extracted data does not match the CRC32
    # * `:planted_central_directory`, `:competing_central_directories`, `:too_many_eocd_records` - there is more than one
    #    central directory which leads to files in the archive. Archives stored inside of the archive do not count
    # * `:unreadable_local_header` - an entry is not where the central directory says it is, or its header is damaged. If this does not raise
    #    the entry gets listed, but `extractor_from` raises {ZipKit::FileReader::LocalHeaderPending} for it
    # * `:path_traversal` - a filename leads outside of the directory the archive gets unpacked to: absolute paths, drive letters, "~",
    #    and "..", even if it is encoded or made of lookalike characters
    # * `:write_through_symlink` - an entry would get written to wherever a symlink points
    # * `:unsafe_filename` - a filename is empty, has control characters, or more than 30 combining characters in a row
    # * `:backslash_in_filename` - some programs on Windows use a backslash as the directory separator. Record this to accept their
    #    archives, and decide for yourself whether `a\b` is a file or a directory with a file in it
    # * `:redundant_path_component` - a filename has empty or "." path components, like `./a` or `a//b`
    # * `:unknown_filename_encoding` - a filename is neither ASCII nor valid UTF-8. Whether it is flagged as UTF-8 does not matter,
    #    archives made on macOS do not have the flag. Record this to accept archives which use legacy encodings
    # * `:conflicting_paths` - two entries unpack to the same path, or need a file to be a directory. Gets recorded when reading straight
    #    ahead, since that also finds the entries which have been left out of the central directory
    # * `:casefold_conflict` - same, but only on macOS and Windows: `Readme` and `README`, or `é` as one character and as `e` with an
    #    accent. Archives made on Linux can have these for honest reasons, so ignore it if you do not unpack to such a filesystem
    # 
    # ## Anomalies which get recorded by default, since they do not harm us
    # 
    # * `:multiple_eocd_records`, `:eocd_comment_size_mismatch`, `:zip64_eocd_mismatch`, `:excess_central_directory_entries`, `:local_header_mismatch`,
    #   `:unicode_path_mismatch`, `:entry_type_mismatch`, `:directory_with_contents`, `:invisible_characters`,
    #   `:unportable_filename`, `:excess_compressed_data`, `:incomplete_recovery`
    # * `:hidden_central_directory` - the archive says it is empty, but has another central directory which leads to files. You get an
    #    empty archive even if you ignore this, only `read_zip_straight_ahead` can find what is not in the central directory
    # * `:symlink` - an entry is a symlink. Zipped macOS applications have these. If you do not expect any, refuse them
    #   with `SanityCheck.default.raise_on(:symlink)`
    # * `:unsupported_entry` - an entry is encrypted, or uses a compression method we do not know. `extractor_from` raises
    #    {ZipKit::FileReader::UnsupportedFeature} for it. Use `raise_on` to find out before you extract the others
    class SanityCheck
      Anomaly = T.let(ZipKit::FileReader::Anomaly, T.untyped)
      ANOMALIES = T.let((Anomaly.constants.map { |name| Anomaly.const_get(name) }.grep(Class) - [Anomaly::UnsafeSymlink])
.map { |anomaly_class| [anomaly_class.kind, anomaly_class] }.to_h.freeze, T.untyped)
      DEFAULT = T.let(new(:raise), T.untyped)
      RECORD_ALL = T.let(new(:record), T.untyped)
      IGNORE_ALL = T.let(new(:ignore), T.untyped)

      # Raises for everything which can harm the reader or the code which extracts the files, and records the rest
      sig { returns(SanityCheck) }
      def self.default; end

      # Looks for everything but never raises because of an anomaly. For looking into what is wrong with an archive.
      sig { returns(SanityCheck) }
      def self.record_all; end

      # Does not look for anything. This is for when you know where the archive comes from, it is broken, and you have to get at whatever is
      # still in it. There are no limits either: a ZIP bomb _will_ go off, and filenames can lead anywhere.
      sig { returns(SanityCheck) }
      def self.very_dangerously_ignore_all; end

      # _@param_ `option` — the value of the `validate:` option
      sig { params(option: T.any(Symbol, SanityCheck)).returns(SanityCheck) }
      def self.from(option); end

      # _@param_ `kind` — the name of an anomaly
      # 
      # _@return_ — whether it is possible to choose what happens
      sig { params(kind: Symbol).returns(T::Boolean) }
      def self.adjustable?(kind); end

      # sord omit - no YARD type given for "fallback", using untyped
      # sord omit - no YARD type given for "reactions", using untyped
      # sord omit - no YARD type given for "settings", using untyped
      sig { params(fallback: T.untyped, reactions: T.untyped, settings: T.untyped).void }
      def initialize(fallback, reactions = {}, settings = {}); end

      # Raise {ZipKit::FileReader::SuspiciousArchive} for these. Works for the anomalies which only get recorded by default too.
      # 
      # _@param_ `kinds` — names of anomalies
      # 
      # _@param_ `settings` — adjusts the settings of the anomaly, if it has any. `nil` removes a limit
      # 
      # _@return_ — a new one
      sig { params(kinds: T::Array[Symbol], settings: T::Hash[T.untyped, T.untyped]).returns(SanityCheck) }
      def raise_on(*kinds, **settings); end

      # Do not raise for these, but add them to {ZipKit::FileReader::Archive#anomalies}
      sig { params(kinds: T::Array[Symbol], settings: T::Hash[T.untyped, T.untyped]).returns(SanityCheck) }
      def record(*kinds, **settings); end

      # Do not look for these at all
      # 
      # _@param_ `kinds` — names of anomalies
      # 
      # _@return_ — a new one
      sig { params(kinds: T::Array[Symbol]).returns(SanityCheck) }
      def ignore(*kinds); end

      # _@param_ `anomaly` — the name of an anomaly, or its class
      # 
      # _@return_ — `:raise`, `:record` or `:ignore`
      sig { params(anomaly: T.any(Symbol, Class)).returns(Symbol) }
      def reaction_to(anomaly); end

      # _@param_ `anomaly` — the name of an anomaly, or its class
      # 
      # _@return_ — the settings of the anomaly
      sig { params(anomaly: T.any(Symbol, Class)).returns(T::Hash[T.untyped, T.untyped]) }
      def settings_for(anomaly); end

      # sord omit - no YARD return type given, using untyped
      sig { returns(T.untyped) }
      def inspect; end

      # sord omit - no YARD type given for "reaction", using untyped
      # sord omit - no YARD type given for "kinds", using untyped
      # sord omit - no YARD type given for "settings", using untyped
      # sord omit - no YARD return type given, using untyped
      sig { params(reaction: T.untyped, kinds: T.untyped, settings: T.untyped).returns(T.untyped) }
      def with(reaction, kinds, settings); end

      # sord omit - no YARD type given for "anomaly", using untyped
      # sord omit - no YARD return type given, using untyped
      sig { params(anomaly: T.untyped).returns(T.untyped) }
      def resolve(anomaly); end

      # sord omit - no YARD type given for "settings", using untyped
      # sord omit - no YARD type given for "anomaly_class", using untyped
      # sord omit - no YARD return type given, using untyped
      sig { params(settings: T.untyped, anomaly_class: T.untyped).returns(T.untyped) }
      def checked(settings, anomaly_class); end
    end

    # Rubocop: convention: Missing top-level class documentation comment.
    class StoredReader
      # sord omit - no YARD type given for "from_io", using untyped
      # sord omit - no YARD type given for "entry", using untyped
      # sord omit - no YARD type given for "detector", using untyped
      sig { params(from_io: T.untyped, entry: T.untyped, detector: T.untyped).void }
      def initialize(from_io, entry, detector); end

      # sord omit - no YARD type given for "n_bytes", using untyped
      # sord omit - no YARD return type given, using untyped
      sig { params(n_bytes: T.untyped).returns(T.untyped) }
      def extract(n_bytes = nil); end

      sig { returns(T::Boolean) }
      def eof?; end

      # _@return_ — what is odd about the data but did not raise. Complete once we are at `eof?`
      sig { returns(T::Array[ZipKit::FileReader::Anomaly]) }
      def anomalies; end

      # sord omit - no YARD return type given, using untyped
      sig { returns(T.untyped) }
      def detect_anomalies; end
    end

    # Looks for anomalies, and decides what to do with the ones it finds: raise, record it, or nothing
    class AnomalyDetector
      Anomaly = T.let(ZipKit::FileReader::Anomaly, T.untyped)
      END_OF_ARCHIVE = T.let([
  Anomaly::CompetingCentralDirectories,
  Anomaly::TooManyEOCDRecords,
  Anomaly::MultipleEOCDRecords
].freeze, T.untyped)
      DAMAGED_END_OF_ARCHIVE = T.let([
  *END_OF_ARCHIVE,
  Anomaly::EOCDCommentSizeMismatch
].freeze, T.untyped)
      EMPTY_ARCHIVE = T.let([
  Anomaly::HiddenCentralDirectory
].freeze, T.untyped)
      CENTRAL_DIRECTORY_LOCATION = T.let([
  Anomaly::Zip64EOCDMismatch,
  Anomaly::TooManyEntries,
  Anomaly::SpoofedEntryCount,
  Anomaly::OversizedCentralDirectory
].freeze, T.untyped)
      CENTRAL_DIRECTORY = T.let([
  Anomaly::PlantedCentralDirectory,
  Anomaly::ExcessCentralDirectoryEntries
].freeze, T.untyped)
      ENTRIES = T.let([
  Anomaly::SpoofedSize,
  Anomaly::OverlappingEntries,
  Anomaly::CompressionBomb,
  Anomaly::ExcessiveUncompressedSize,
  Anomaly::PathTraversal,
  Anomaly::UnsafeFilename,
  Anomaly::BackslashInFilename,
  Anomaly::RedundantPathComponent,
  Anomaly::UnknownFilenameEncoding,
  Anomaly::WriteThroughSymlink,
  Anomaly::ConflictingPaths,
  Anomaly::CasefoldConflict,
  Anomaly::Symlink,
  Anomaly::UnsupportedEntry,
  Anomaly::EntryTypeMismatch,
  Anomaly::DirectoryWithContents,
  Anomaly::UnicodePathMismatch,
  Anomaly::InvisibleCharacters,
  Anomaly::UnportableFilename
].freeze, T.untyped)
      RECOVERED_ENTRIES = T.let([
  Anomaly::IncompleteRecovery,
  *(ENTRIES - [Anomaly::OverlappingEntries])
].freeze, T.untyped)
      MISSING_LOCAL_HEADER = T.let([
  Anomaly::UnreadableLocalHeader
].freeze, T.untyped)
      LOCAL_HEADER = T.let([
  Anomaly::LocalHeaderMismatch,
  Anomaly::OverlappingEntries
].freeze, T.untyped)
      STORED_DATA = T.let([
  Anomaly::ChecksumMismatch
].freeze, T.untyped)
      DEFLATED_DATA = T.let([
  Anomaly::UncompressedSizeMismatch,
  Anomaly::ChecksumMismatch,
  Anomaly::ExcessCompressedData
].freeze, T.untyped)
      MAX_RECORDED_PER_KIND = T.let(100, T.untyped)

      # _@param_ `sanity_check` — tells which anomalies raise, and which ones to look for
      sig { params(sanity_check: ZipKit::FileReader::SanityCheck).void }
      def initialize(sanity_check); end

      # _@param_ `anomaly_classes` — what to look for
      # 
      # _@param_ `facts` — everything known about the archive at this point, see {ZipKit::FileReader::Anomaly.detect}
      sig { params(anomaly_classes: T::Array[Class], facts: T::Hash[T.untyped, T.untyped]).void }
      def detect(anomaly_classes, **facts); end

      # Tells whether we can skip collecting the facts for an anomaly
      # 
      # _@param_ `anomaly_class`
      sig { params(anomaly_class: Class).returns(T::Boolean) }
      def ignores?(anomaly_class); end

      # _@param_ `anomaly_class`
      sig { params(anomaly_class: Class).returns(T::Boolean) }
      def raises_on?(anomaly_class); end

      # sord omit - no YARD type given for "anomaly_class", using untyped
      sig { params(anomaly_class: T.untyped).returns(T::Boolean) }
      def enough_of?(anomaly_class); end

      # sord omit - no YARD type given for "anomaly", using untyped
      # sord omit - no YARD return type given, using untyped
      sig { params(anomaly: T.untyped).returns(T.untyped) }
      def record(anomaly); end

      # _@return_ — the ones we did not raise for
      sig { returns(T::Array[ZipKit::FileReader::Anomaly]) }
      attr_reader :anomalies
    end

    # Rubocop: convention: Missing top-level class documentation comment.
    class InflatingReader
      Anomaly = T.let(ZipKit::FileReader::Anomaly, T.untyped)
      MAX_INFLATED_BYTES = T.let(16 * 1024 * 1024, T.untyped)
      COMPRESSED_SLICE_SIZE = T.let(4 * 1024, T.untyped)

      # sord omit - no YARD type given for "from_io", using untyped
      # sord omit - no YARD type given for "entry", using untyped
      # sord omit - no YARD type given for "detector", using untyped
      sig { params(from_io: T.untyped, entry: T.untyped, detector: T.untyped).void }
      def initialize(from_io, entry, detector); end

      # sord omit - no YARD type given for "n_bytes", using untyped
      # sord omit - no YARD return type given, using untyped
      sig { params(n_bytes: T.untyped).returns(T.untyped) }
      def extract(n_bytes = nil); end

      sig { returns(T::Boolean) }
      def eof?; end

      # _@return_ — what is odd about the data but did not raise. Complete once we are at `eof?`
      sig { returns(T::Array[ZipKit::FileReader::Anomaly]) }
      def anomalies; end

      # sord omit - no YARD return type given, using untyped
      sig { returns(T.untyped) }
      def unread; end

      # sord omit - no YARD return type given, using untyped
      sig { returns(T.untyped) }
      def pending; end

      # sord omit - no YARD type given for "n_bytes", using untyped
      # sord omit - no YARD return type given, using untyped
      sig { params(n_bytes: T.untyped).returns(T.untyped) }
      def read_compressed(n_bytes); end

      # sord omit - no YARD return type given, using untyped
      sig { returns(T.untyped) }
      def detect_anomalies; end

      # sord omit - no YARD return type given, using untyped
      # When given a block, `inflate` can return once it is out of input while zlib still has output pending - up to
      # the entire contents of a small entry. More input would push it out, but at the end of the data there is none
      sig { params(blk: T.untyped).returns(T.untyped) }
      def drain_inflater(&blk); end

      # sord omit - no YARD return type given, using untyped
      sig { returns(T.untyped) }
      def raise_truncated; end
    end

    # Finds out where the symlinks in an archive lead, and raises if one leads anywhere but to a file or directory
    # which is in the same archive:
    # 
    #     archive = FileReader.read_zip_structure(io: f)
    #     symlinks = FileReader::SymlinkResolver.new(entries: archive, io: f)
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
    class SymlinkResolver
      MAX_PATH_SIZE = T.let(4096, T.untyped)
      MAX_LINKS_TO_FOLLOW = T.let(40, T.untyped)

      # sord duck - #seek looks like a duck type, replacing with untyped
      # sord duck - #read looks like a duck type, replacing with untyped
      # _@param_ `entries` — all the entries of the archive. Their local headers must have been read
      # 
      # _@param_ `io` — the IO the entries have been read from
      sig { params(entries: T::Enumerable[ZipKit::FileReader::ZipEntry], io: T.untyped).void }
      def initialize(entries:, io:); end

      # Returns the path the symlink leads to once all the symlinks on the way there have been followed. It is the
      # path of a file or a directory in the archive - a directory gets returned without the trailing slash, and
      # is not guaranteed to have its own entry. The root of the archive is ".".
      # 
      # _@param_ `entry` — a symlink, one of the entries given to the constructor
      # 
      # _@return_ — the path relative to the root of the archive, in binary encoding like {ZipEntry#filename}
      sig { params(entry: ZipKit::FileReader::ZipEntry).returns(String) }
      def realpath(entry); end

      # sord omit - no YARD type given for "entry", using untyped
      # sord omit - no YARD type given for "depth", using untyped
      # sord omit - no YARD return type given, using untyped
      # _@param_ `requested_entry` — the symlink the caller has asked about, `entry` can be another one which is on the way
      sig { params(entry: T.untyped, requested_entry: T.untyped, depth: T.untyped).returns(T.untyped) }
      def resolve(entry, requested_entry, depth); end

      # sord omit - no YARD type given for "path", using untyped
      # sord omit - no YARD type given for "requested_entry", using untyped
      # sord omit - no YARD type given for "depth", using untyped
      # sord omit - no YARD return type given, using untyped
      sig { params(path: T.untyped, requested_entry: T.untyped, depth: T.untyped).returns(T.untyped) }
      def follow(path, requested_entry, depth); end

      # sord omit - no YARD type given for "entry", using untyped
      # sord omit - no YARD type given for "requested_entry", using untyped
      # sord omit - no YARD return type given, using untyped
      sig { params(entry: T.untyped, requested_entry: T.untyped).returns(T.untyped) }
      def read_target(entry, requested_entry); end

      # sord omit - no YARD type given for "path", using untyped
      # Directories do not need to have an entry. Storing all the ancestors of every path would be
      # quadratic for "a/a/a/a/...", but in a sorted list whatever is inside of the directory comes right after it.
      sig { params(path: T.untyped).returns(T::Boolean) }
      def directory_at?(path); end

      # sord omit - no YARD type given for "path", using untyped
      # sord omit - no YARD return type given, using untyped
      sig { params(path: T.untyped).returns(T.untyped) }
      def parent_of(path); end

      # sord omit - no YARD type given for "entry", using untyped
      # sord omit - no YARD return type given, using untyped
      sig { params(entry: T.untyped).returns(T.untyped) }
      def path_of(entry); end

      # sord omit - no YARD type given for "path", using untyped
      # sord omit - no YARD return type given, using untyped
      sig { params(path: T.untyped).returns(T.untyped) }
      def quote(path); end

      # sord omit - no YARD type given for "entry", using untyped
      # sord omit - no YARD type given for "problem", using untyped
      # sord omit - no YARD return type given, using untyped
      sig { params(entry: T.untyped, problem: T.untyped).returns(T.untyped) }
      def unsafe!(entry, problem); end

      class Resolved < Struct
        # Returns the value of attribute path
        sig { returns(Object) }
        attr_accessor :path

        # Returns the value of attribute num_links
        sig { returns(Object) }
        attr_accessor :num_links
      end
    end

    # Represents a file within the ZIP archive being read. This is different from
    # the Entry object used in Streamer for ZIP writing, since during writing more
    # data can be kept in memory for immediate use.
    class ZipEntry
      UNIX_HOSTS = T.let([3, 19].freeze, T.untyped)
      TYPE_MASK = T.let(0o170000, T.untyped)
      TYPE_SYMLINK = T.let(0o120000, T.untyped)
      TYPE_DIRECTORY = T.let(0o040000, T.untyped)
      TYPE_FILE = T.let(0o100000, T.untyped)
      SPECIAL_TYPES = T.let([0o010000, 0o020000, 0o060000, 0o140000].freeze, T.untyped)
      KNOWN_TYPES = T.let([TYPE_SYMLINK, TYPE_DIRECTORY, TYPE_FILE, *SPECIAL_TYPES].freeze, T.untyped)

      # sord omit - no YARD type given for "from_io", using untyped
      # Returns a reader for the actual compressed data of the entry.
      # 
      #   reader = entry.extractor_from(source_file)
      #   outfile << reader.extract(512 * 1024) until reader.eof?
      # 
      # The reader raises {InvalidStructure} if the data is damaged or ends prematurely, and {SuspiciousArchive} if it does not inflate
      # to the declared uncompressed size or does not match the CRC32 - unless the {SanityCheck} used for reading the archive says otherwise.
      # A CRC32 mismatch, or too little data, can only be found out at the very end, once you already have most of the data - so do not
      # use what you have extracted until the reader is at `eof?`. For an empty entry a CRC32 mismatch raises right away.
      # 
      # The argument of `extract` is how many bytes of _compressed_ data to read, and those can inflate to a thousand times as much.
      # So a single call returns about 16 MB at most (or about as many bytes as you have asked to read, if that is more), and the next
      # one picks up from there. Without an argument `extract` returns everything that is left, however much that is.
      # 
      # What is odd about the data but does not raise is available from the `anomalies` of the reader once it is at `eof?`
      # 
      # _@return_ — the reader for the data
      sig { params(from_io: T.untyped).returns(T.any(StoredReader, InflatingReader)) }
      def extractor_from(from_io); end

      # Tells why we can't extract the entry. This is known without reading the local headers. To refuse archives which have
      # such entries use `SanityCheck.default.raise_on(:unsupported_entry)`
      # 
      # _@return_ — nil if we can extract it
      sig { returns(T.nilable(String)) }
      def unsupported_feature; end

      # Tells whether the entry is a symbolic link. The contents of such an entry is the path the link points to.
      # 
      # The information about the type of the entry is only available from the central directory, so for entries
      # you get from `read_zip_straight_ahead` this is always `false`.
      sig { returns(T::Boolean) }
      def symlink?; end

      # Tells whether the entry is a directory. We go by the trailing slash of the filename, since
      # that is what the ZIP specification prescribes and it is always available
      sig { returns(T::Boolean) }
      def directory?; end

      # Tells whether the attributes of the entry say that it is a directory while the filename says it is a file, or
      # the other way around
      sig { returns(T::Boolean) }
      def ambiguous_type?; end

      # Tells whether the entry is a device, a named pipe or a socket
      sig { returns(T::Boolean) }
      def special_file?; end

      # Tells whether the entry is a regular file - so not a directory, not a symlink, and not a special file
      sig { returns(T::Boolean) }
      def file?; end

      # Returns the permissions of the entry, for use with `File.chmod`. This does not include the setuid, setgid
      # and sticky bits, use {#special_permissions?} to find out if there are any.
      # 
      # _@return_ — the permissions, or nil if the archive does not have them
      sig { returns(T.nilable(Integer)) }
      def unix_permissions; end

      # Tells whether the entry has the setuid, setgid or sticky bit set. An executable with setuid or setgid runs
      # with the privileges of its owner, no matter who starts it.
      sig { returns(T::Boolean) }
      def special_permissions?; end

      # sord duck - #seek looks like a duck type, replacing with untyped
      # sord duck - #read looks like a duck type, replacing with untyped
      # Reads where the symlink points to. This is what is in the archive verbatim and can be _anything_, including
      # an absolute path. Use {SymlinkResolver} to find out where it leads, and whether it is safe to create.
      # 
      # _@param_ `from_io` — the IO the entry has been read from
      # 
      # _@return_ — the target of the symlink, in binary encoding
      sig { params(from_io: T.untyped).returns(String) }
      def symlink_target_from(from_io); end

      # _@return_ — at what offset you should start reading
      # for the compressed data in your original IO object
      sig { returns(Integer) }
      def compressed_data_offset; end

      # Tells whether the compressed data offset is already known for this entry
      sig { returns(T::Boolean) }
      def known_offset?; end

      # Tells whether the entry uses a data descriptor (this is defined
      # by bit 3 in the GP flags).
      sig { returns(T::Boolean) }
      def uses_data_descriptor?; end

      # Tells whether the entry is encrypted (this is defined
      # by bit 0 in the GP flags). We can't extract those.
      sig { returns(T::Boolean) }
      def encrypted?; end

      # sord infer - inferred type of parameter "offset" as Integer using getter's return type
      # sord omit - no YARD return type given, using untyped
      # Sets the offset at which the compressed data for this file starts in the ZIP.
      # By default, the value will be set by the Reader for you. If you use delayed
      # reading, you need to set it by using the `get_compressed_data_offset` on the Reader:
      # 
      #     entry.compressed_data_offset = reader.get_compressed_data_offset(io: file,
      #            local_file_header_offset: entry.local_header_offset)
      sig { params(offset: Integer).returns(T.untyped) }
      def compressed_data_offset=(offset); end

      # sord omit - no YARD return type given, using untyped
      # The upper half of the attributes is only defined to be the Unix mode for Unix-like hosts. But there are
      # archivers which say they are on DOS and store it regardless (p7zip did), and there are programs which use it
      # without looking at the host. So for the other hosts we believe the mode if it has a valid file type.
      sig { returns(T.untyped) }
      def unix_mode; end

      # sord omit - no YARD return type given, using untyped
      sig { returns(T.untyped) }
      def unix_type; end

      # _@return_ — bit-packed version signature of the program that made the archive
      sig { returns(Integer) }
      attr_accessor :made_by

      # _@return_ — ZIP version support needed to extract this file
      sig { returns(Integer) }
      attr_accessor :version_needed_to_extract

      # _@return_ — bit-packed general purpose flags
      sig { returns(Integer) }
      attr_accessor :gp_flags

      # _@return_ — Storage mode (0 for stored, 8 for deflate)
      sig { returns(Integer) }
      attr_accessor :storage_mode

      # _@return_ — the bit-packed DOS time
      sig { returns(Integer) }
      attr_accessor :dos_time

      # _@return_ — the bit-packed DOS date
      sig { returns(Integer) }
      attr_accessor :dos_date

      # _@return_ — the CRC32 checksum of this file
      sig { returns(Integer) }
      attr_accessor :crc32

      # _@return_ — size of compressed file data in the ZIP
      sig { returns(Integer) }
      attr_accessor :compressed_size

      # _@return_ — size of the file once uncompressed
      sig { returns(Integer) }
      attr_accessor :uncompressed_size

      # _@return_ — the filename
      sig { returns(String) }
      attr_accessor :filename

      # _@return_ — disk number where this file starts
      sig { returns(Integer) }
      attr_accessor :disk_number_start

      # _@return_ — internal attributes of the file
      sig { returns(Integer) }
      attr_accessor :internal_attrs

      # _@return_ — external attributes of the file
      sig { returns(Integer) }
      attr_accessor :external_attrs

      # _@return_ — at what offset the local file header starts
      # in your original IO object
      sig { returns(Integer) }
      attr_accessor :local_file_header_offset

      # _@return_ — the file comment
      sig { returns(String) }
      attr_accessor :comment

      # _@return_ — the filename from the Info-ZIP Unicode path extra field, if there is one
      sig { returns(T.nilable(String)) }
      attr_accessor :unicode_path

      sig { returns(SanityCheck) }
      attr_accessor :sanity_check
    end
  end

  # Used when you need to supply a destination IO for some
  # write operations, but want to discard the data (like when
  # estimating the size of a ZIP)
  module NullWriter
    # _@param_ `_` — the data to write
    sig { params(_: String).returns(T.self_type) }
    def self.<<(_); end
  end

  # Alows reading the central directory of a remote ZIP file without
  # downloading the entire file. The central directory provides the
  # offsets at which the actual file contents is located. You can then
  # use the `Range:` HTTP headers to download those entries separately.
  # 
  # Please read the security warning in `FileReader` _VERY CAREFULLY_
  # before you use this module.
  module RemoteUncap
    # {ZipKit::FileReader} when reading
    # files within the remote archive
    # 
    # _@param_ `uri` — the HTTP(S) URL to read the ZIP footer from
    # 
    # _@param_ `reader_class` — which class to use for reading
    # 
    # _@param_ `options_for_zip_reader` — any additional options to give to
    # 
    # _@return_ — metadata about the
    sig { params(uri: String, reader_class: Class, options_for_zip_reader: T::Hash[T.untyped, T.untyped]).returns(ZipKit::FileReader::Archive) }
    def self.files_within_zip_at(uri, reader_class: ZipKit::FileReader, **options_for_zip_reader); end
  end

  # A simple stateful class for keeping track of a CRC32 value through multiple writes
  class StreamCRC32
    include ZipKit::WriteShovel
    STRINGS_HAVE_CAPACITY_SUPPORT = T.let(begin
  String.new("", capacity: 1)
  true
rescue ArgumentError
  false
end, T.untyped)
    CRC_BUF_SIZE = T.let(1024 * 512, T.untyped)

    # Compute a CRC32 value from an IO object. The object should respond to `read` and `eof?`
    # 
    # _@param_ `io` — the IO to read the data from
    # 
    # _@return_ — the computed CRC32 value
    sig { params(io: IO).returns(Integer) }
    def self.from_io(io); end

    # Creates a new streaming CRC32 calculator
    sig { void }
    def initialize; end

    # Append data to the CRC32. Updates the contained CRC32 value in place.
    # 
    # _@param_ `blob` — the string to compute the CRC32 from
    sig { params(blob: String).returns(T.self_type) }
    def <<(blob); end

    # Returns the CRC32 value computed so far
    # 
    # _@return_ — the updated CRC32 value for all the blobs so far
    sig { returns(Integer) }
    def to_i; end

    # Appends a known CRC32 value to the current one, and combines the
    # contained CRC32 value in-place.
    # 
    # _@param_ `crc32` — the CRC32 value to append
    # 
    # _@param_ `blob_size` — the size of the daata the `crc32` is computed from
    # 
    # _@return_ — the updated CRC32 value for all the blobs so far
    sig { params(crc32: Integer, blob_size: Integer).returns(Integer) }
    def append(crc32, blob_size); end

    # Writes the given data to the output stream. Allows the object to be used as
    # a target for `IO.copy_stream(from, to)`
    # 
    # _@param_ `bytes` — the binary string to write (part of the uncompressed file)
    # 
    # _@return_ — the number of bytes written (will always be the bytesize of `bytes`)
    sig { params(bytes: String).returns(Integer) }
    def write(bytes); end
  end

  # Some operations (such as CRC32) benefit when they are performed
  # on larger chunks of data. In certain use cases, it is possible that
  # the consumer of ZipKit is going to be writing small chunks
  # in rapid succession, so CRC32 is going to have to perform a lot of
  # CRC32 combine operations - and this adds up. Since the CRC32 value
  # is usually not needed until the complete output has completed
  # we can buffer at least some amount of data before computing CRC32 over it.
  # We also use this buffer for output via Rack, where some amount of buffering
  # helps reduce the number of syscalls made by the webserver. ZipKit performs
  # lots of very small writes, and some degree of speedup (about 20%) can be achieved
  # with a buffer of a few KB.
  # 
  # The WriteBuffer is also useful in front of a `write_file` / `write_deflated_file` writable
  # if you are going to be appending lots of tiny strings (like XML fragments) to it. Every write
  # into a writable goes through Zlib separately, so coalescing those writes into bigger chunks
  # is much faster.
  # 
  # All strings appended to the WriteBuffer are appended as bytes, and the buffer String
  # given to the writable is always in binary encoding (`Encoding::BINARY`). You can therefore mix
  # binary strings and strings in other encodings (for instance UTF-8 with non-ASCII characters)
  # without getting an `Encoding::CompatibilityError`. No intermediate copies of the strings
  # you append (like `String#b` would create) are made.
  # 
  # Note that there is no guarantee that the write buffer is going to flush at exactly
  # the given `buffer_size`. The buffer gets flushed when the next write would make it exceed
  # `buffer_size`, so the chunks it outputs are usually a bit smaller than that (strings with
  # multibyte characters can make it go slightly over). For writes of `buffer_size` or larger
  # it will first `flush` and then write through the oversized chunk, without buffering it.
  # This helps conserve memory. Also note that the buffer will *not* duplicate strings for you
  # and *will* yield the same buffer String over and over, so if you are storing it in an
  # Array you might need to duplicate it.
  # 
  # Note also that the WriteBuffer assumes that the object it `<<`-writes into is going
  # to **consume** in some way the string that it passes in. After the `<<` method returns,
  # the WriteBuffer will be cleared, and it passes the same String reference on every call
  # to `<<`. Therefore, if you need to retain the output of the WriteBuffer in, say, an Array,
  # you might need to `.dup` the `String` it gives you.
  class WriteBuffer
    APPEND_AS_BYTES = T.let(String.instance_methods.include?(:append_as_bytes), T.untyped)

    # sord duck - #<< looks like a duck type, replacing with untyped
    # Creates a new WriteBuffer bypassing into a given writable object
    # 
    # _@param_ `writable` — An object that responds to `#<<` with a String as argument
    # 
    # _@param_ `buffer_size` — How many bytes to buffer
    sig { params(writable: T.untyped, buffer_size: Integer).void }
    def initialize(writable, buffer_size); end

    # Appends the given data to the write buffer, and flushes the buffer into the
    # writable if the buffer size exceeds the `buffer_size` given at initialization
    # 
    # _@param_ `string` — data to be written
    # 
    # _@return_ — self
    sig { params(string: String).returns(T.untyped) }
    def <<(string); end

    # Explicitly flushes the buffer if it contains anything
    # 
    # _@return_ — self
    sig { returns(T.untyped) }
    def flush; end

    # sord omit - no YARD type given for "string", using untyped
    # sord omit - no YARD return type given, using untyped
    # Appends the bytes of the string without copying it. Without String#append_as_bytes (Ruby < 3.4)
    # String#<< is used, which may change the encoding of the buffer or raise if the encodings are
    # incompatible - in that case we append the bytes of the string instead. The buffer is forced
    # back into binary before it is handed to the writable, see `flush`.
    sig { params(string: T.untyped).returns(T.untyped) }
    def append_bytes(string); end
  end

  # A lot of objects in ZipKit accept bytes that may be sent
  # to the `<<` operator (the "shovel" operator). This is in the tradition
  # of late Jim Weirich and his Builder gem. In [this presentation](https://youtu.be/1BVFlvRPZVM?t=2403)
  # he justifies this design very eloquently. In ZipKit we follow this example.
  # However, there is a number of methods in Ruby - including the standard library -
  # which expect your object to implement the `write` method instead. Since the `write`
  # method can be expressed in terms of the `<<` method, why not allow all ZipKit
  # "IO-ish" things to also respond to `write`? This is what this module does.
  # Jim would be proud. We miss you, Jim.
  module WriteShovel
    # Writes the given data to the output stream. Allows the object to be used as
    # a target for `IO.copy_stream(from, to)`
    # 
    # _@param_ `bytes` — the binary string to write (part of the uncompressed file)
    # 
    # _@return_ — the number of bytes written (will always be the bytesize of `bytes`)
    sig { params(bytes: String).returns(Integer) }
    def write(bytes); end
  end

  module ZlibCleanup
    # sord warn - "Zlib::Deflater?" does not appear to be a type
    # This method is used to flush and close the native zlib handles
    # should an archiving routine encounter an error. This is necessary,
    # since otherwise unclosed deflaters may hang around in memory
    # indefinitely, creating leaks.
    # 
    # _@param_ `deflater` — the deflater to safely finish and close
    # 
    # _@return_ — void
    sig { params(deflater: SORD_ERROR_ZlibDeflater).returns(T.untyped) }
    def safely_dispose_of_incomplete_deflater(deflater); end
  end

  # Permits Deflate compression in independent blocks. The workflow is as follows:
  # 
  # * Run every block to compress through deflate_chunk, remove the header,
  #   footer and adler32 from the result
  # * Write out the compressed block bodies (the ones deflate_chunk returns)
  #   to your output, in sequence
  # * Write out the footer (\03\00)
  # 
  # The resulting stream is guaranteed to be handled properly by all zip
  # unarchiving tools, including the BOMArchiveHelper/ArchiveUtility on OSX.
  # 
  # You could also build a compressor for Rubyzip using this module quite easily,
  # even though this is outside the scope of the library.
  # 
  # When you deflate the chunks separately, you need to write the end marker
  # yourself (using `write_terminator`).
  # If you just want to deflate a large IO's contents, use
  # `deflate_in_blocks_and_terminate` to have the end marker written out for you.
  # 
  # Basic usage to compress a file in parts:
  # 
  #     source_file = File.open('12_gigs.bin', 'rb')
  #     compressed = Tempfile.new
  #     # Will not compress everything in memory, but do it per chunk to spare
  #       memory. `compressed`
  #     # will be written to at the end of each chunk.
  #     ZipKit::BlockDeflate.deflate_in_blocks_and_terminate(source_file,
  #                                                             compressed)
  # 
  # You can also do the same to parts that you will later concatenate together
  # elsewhere, in that case you need to skip the end marker:
  # 
  #     compressed = Tempfile.new
  #     ZipKit::BlockDeflate.deflate_in_blocks(File.open('part1.bin', 'rb),
  #                                               compressed)
  #     ZipKit::BlockDeflate.deflate_in_blocks(File.open('part2.bin', 'rb),
  #                                               compressed)
  #     ZipKit::BlockDeflate.deflate_in_blocks(File.open('partN.bin', 'rb),
  #                                               compressed)
  #     ZipKit::BlockDeflate.write_terminator(compressed)
  # 
  # You can also elect to just compress strings in memory (to splice them later):
  # 
  #     compressed_string = ZipKit::BlockDeflate.deflate_chunk(big_string)
  class BlockDeflate
    DEFAULT_BLOCKSIZE = T.let(1_024 * 1024 * 5, T.untyped)
    END_MARKER = T.let([3, 0].pack("C*").freeze, T.untyped)
    VALID_COMPRESSIONS = T.let((Zlib::DEFAULT_COMPRESSION..Zlib::BEST_COMPRESSION).to_a.freeze, T.untyped)

    # Write the end marker (\x3\x0) to the given IO.
    # 
    # `output_io` can also be a {ZipKit::Streamer} to expedite ops.
    # 
    # _@param_ `output_io` — the stream to write to (should respond to `:<<`)
    # 
    # _@return_ — number of bytes written to `output_io`
    sig { params(output_io: IO).returns(Integer) }
    def self.write_terminator(output_io); end

    # Compress a given binary string and flush the deflate stream at byte boundary.
    # The returned string can be spliced into another deflate stream.
    # 
    # _@param_ `bytes` — Bytes to compress
    # 
    # _@param_ `level` — Zlib compression level (defaults to `Zlib::DEFAULT_COMPRESSION`)
    # 
    # _@return_ — compressed bytes
    sig { params(bytes: String, level: Integer).returns(String) }
    def self.deflate_chunk(bytes, level: Zlib::DEFAULT_COMPRESSION); end

    # Compress the contents of input_io into output_io, in blocks
    # of block_size. Aligns the parts so that they can be concatenated later.
    # Writes deflate end marker (\x3\x0) into `output_io` as the final step, so
    # the contents of `output_io` can be spliced verbatim into a ZIP archive.
    # 
    # Once the write completes, no more parts for concatenation should be written to
    # the same stream.
    # 
    # `output_io` can also be a {ZipKit::Streamer} to expedite ops.
    # 
    # _@param_ `input_io` — the stream to read from (should respond to `:read`)
    # 
    # _@param_ `output_io` — the stream to write to (should respond to `:<<`)
    # 
    # _@param_ `level` — Zlib compression level (defaults to `Zlib::DEFAULT_COMPRESSION`)
    # 
    # _@param_ `block_size` — The block size to use (defaults to `DEFAULT_BLOCKSIZE`)
    # 
    # _@return_ — number of bytes written to `output_io`
    sig do
      params(
        input_io: IO,
        output_io: IO,
        level: Integer,
        block_size: Integer
      ).returns(Integer)
    end
    def self.deflate_in_blocks_and_terminate(input_io, output_io, level: Zlib::DEFAULT_COMPRESSION, block_size: DEFAULT_BLOCKSIZE); end

    # Compress the contents of input_io into output_io, in blocks
    # of block_size. Align the parts so that they can be concatenated later.
    # Will not write the deflate end marker (\x3\x0) so more parts can be written
    # later and succesfully read back in provided the end marker wll be written.
    # 
    # `output_io` can also be a {ZipKit::Streamer} to expedite ops.
    # 
    # _@param_ `input_io` — the stream to read from (should respond to `:read`)
    # 
    # _@param_ `output_io` — the stream to write to (should respond to `:<<`)
    # 
    # _@param_ `level` — Zlib compression level (defaults to `Zlib::DEFAULT_COMPRESSION`)
    # 
    # _@param_ `block_size` — The block size to use (defaults to `DEFAULT_BLOCKSIZE`)
    # 
    # _@return_ — number of bytes written to `output_io`
    sig do
      params(
        input_io: IO,
        output_io: IO,
        level: Integer,
        block_size: Integer
      ).returns(Integer)
    end
    def self.deflate_in_blocks(input_io, output_io, level: Zlib::DEFAULT_COMPRESSION, block_size: DEFAULT_BLOCKSIZE); end
  end

  # Helps to estimate archive sizes
  class SizeEstimator
    # Creates a new estimator with a Streamer object. Normally you should use
    # `estimate` instead an not use this method directly.
    # 
    # _@param_ `streamer`
    sig { params(streamer: ZipKit::Streamer).void }
    def initialize(streamer); end

    # Performs the estimate using fake archiving. It needs to know the sizes of the
    # entries upfront. Usage:
    # 
    #     expected_zip_size = SizeEstimator.estimate do | estimator |
    #       estimator.add_stored_entry(filename: "file.doc", size: 898291)
    #       estimator.add_deflated_entry(filename: "family.tif",
    #               uncompressed_size: 89281911, compressed_size: 121908)
    #     end
    # 
    # _@param_ `kwargs_for_streamer_new` — Any options to pass to Streamer, see {Streamer#initialize}
    # 
    # _@return_ — the size of the resulting archive, in bytes
    sig { params(kwargs_for_streamer_new: T.untyped, blk: T.proc.params(estimator: SizeEstimator).void).returns(Integer) }
    def self.estimate(**kwargs_for_streamer_new, &blk); end

    # Add a fake entry to the archive, to see how big it is going to be in the end.
    # 
    # _@param_ `filename` — the name of the file (filenames are variable-width in the ZIP)
    # 
    # _@param_ `size` — size of the uncompressed entry
    # 
    # _@param_ `use_data_descriptor` — whether there is going to be a data descriptor written after the entry body, to specify size. You must enable this if you are going to be using {Streamer#write_stored_file} as otherwise your estimated size is not going to be accurate
    # 
    # _@return_ — self
    sig { params(filename: String, size: Integer, use_data_descriptor: T::Boolean).returns(T.untyped) }
    def add_stored_entry(filename:, size:, use_data_descriptor: false); end

    # Add a fake entry to the archive, to see how big it is going to be in the end.
    # 
    # _@param_ `filename` — the name of the file (filenames are variable-width in the ZIP)
    # 
    # _@param_ `uncompressed_size` — size of the uncompressed entry
    # 
    # _@param_ `compressed_size` — size of the compressed entry
    # 
    # _@param_ `use_data_descriptor` — whether there is going to be a data descriptor written after the entry body, to specify size. You must enable this if you are going to be using {Streamer#write_deflated_file} as otherwise your estimated size is not going to be accurate
    # 
    # _@return_ — self
    sig do
      params(
        filename: String,
        uncompressed_size: Integer,
        compressed_size: Integer,
        use_data_descriptor: T::Boolean
      ).returns(T.untyped)
    end
    def add_deflated_entry(filename:, uncompressed_size:, compressed_size:, use_data_descriptor: false); end

    # Add the `mimetype` entry an EPUB (OCF) or OpenDocument container starts with,
    # see {Streamer#write_mimetype_file}.
    # 
    # _@param_ `media_type` — the media type, like "application/epub+zip"
    # 
    # _@return_ — self
    sig { params(media_type: String).returns(T.untyped) }
    def add_mimetype_entry(media_type:); end

    # Add an empty directory to the archive.
    # 
    # _@param_ `dirname` — the name of the directory
    # 
    # _@return_ — self
    sig { params(dirname: String).returns(T.untyped) }
    def add_empty_directory_entry(dirname:); end
  end

  # A tiny wrapper over any object that supports :<<.
  # Adds :tell and :advance_position_by. This is needed for write destinations
  # which do not respond to `#pos` or `#tell`. A lot of ZIP archive format parts
  # include "offsets in archive" - a byte offset from the start of file. Keeping
  # track of this value is what this object will do. It also allows "advancing"
  # this value if data gets written using a bypass (such as `IO#sendfile`)
  class WriteAndTell
    include ZipKit::WriteShovel

    # sord omit - no YARD type given for "io", using untyped
    sig { params(io: T.untyped).void }
    def initialize(io); end

    # sord omit - no YARD type given for "bytes", using untyped
    # sord omit - no YARD return type given, using untyped
    sig { params(bytes: T.untyped).returns(T.untyped) }
    def <<(bytes); end

    # sord omit - no YARD type given for "num_bytes", using untyped
    # sord omit - no YARD return type given, using untyped
    sig { params(num_bytes: T.untyped).returns(T.untyped) }
    def advance_position_by(num_bytes); end

    # sord omit - no YARD return type given, using untyped
    sig { returns(T.untyped) }
    def tell; end

    # Writes the given data to the output stream. Allows the object to be used as
    # a target for `IO.copy_stream(from, to)`
    # 
    # _@param_ `bytes` — the binary string to write (part of the uncompressed file)
    # 
    # _@return_ — the number of bytes written (will always be the bytesize of `bytes`)
    sig { params(bytes: String).returns(Integer) }
    def write(bytes); end
  end

  # Should be included into a Rails controller for easy ZIP output from any action.
  module RailsStreaming
    # Opens a {ZipKit::Streamer} and yields it to the caller. The output of the streamer
    # will be sent through to the HTTP response body as it gets produced.
    # 
    # Note that there is an important difference in how this method works, depending whether
    # you use it in a controller which includes `ActionController::Live` vs. one that does not.
    # With a standard `ActionController` this method will assign a response body, but streaming
    # will begin when your action method returns. With `ActionController::Live` the streaming
    # will begin immediately, before the method returns. In all other aspects the method should
    # stream correctly in both types of controllers.
    # 
    # If you encounter buffering (streaming does not start for a very long time) you probably
    # have a piece of Rack middleware in your stack which buffers. Known offenders are `Rack::ContentLength`,
    # `Rack::MiniProfiler` and `Rack::ETag`. ZipKit will try to work around these but it is not
    # always possible. If you encounter buffering, examine your middleware stack and try to suss
    # out whether any middleware might be buffering. You can also try setting `use_chunked_transfer_encoding`
    # to `true` - this is not recommended but sometimes necessary, for example to bypass `Rack::ContentLength`.
    # 
    # _@param_ `filename` — name of the file for the Content-Disposition header
    # 
    # _@param_ `type` — the content type (MIME type) of the archive being output
    # 
    # _@param_ `use_chunked_transfer_encoding` — whether to forcibly encode output as chunked. Normally you should not need this.
    # 
    # _@param_ `output_enumerator_options` — options that will be passed to the OutputEnumerator - these include options for the Streamer. See {ZipKit::OutputEnumerator#initialize} for the full list of options.
    # 
    # _@return_ — always returns true
    sig do
      params(
        filename: String,
        type: String,
        use_chunked_transfer_encoding: T::Boolean,
        output_enumerator_options: T::Hash[T.untyped, T.untyped],
        zip_streaming_blk: T.proc.params(zip: ZipKit::Streamer).void
      ).returns(T::Boolean)
    end
    def zip_kit_stream(filename: "download.zip", type: "application/zip", use_chunked_transfer_encoding: false, **output_enumerator_options, &zip_streaming_blk); end
  end

  # The output enumerator makes it possible to "pull" from a ZipKit streamer
  # object instead of having it "push" writes to you. It will "stash" the block which
  # writes the ZIP archive through the streamer, and when you call `each` on the Enumerator
  # it will yield you the bytes the block writes. Since it is an enumerator you can
  # use `next` to take chunks written by the ZipKit streamer one by one. It can be very
  # convenient when you need to segment your ZIP output into bigger chunks for, say,
  # uploading them to a cloud storage provider such as S3.
  # 
  # Another use of the `OutputEnumerator` is as a Rack response body - since a Rack
  # response body object must support `#each` yielding successive binary strings.
  # Which is exactly what `OutputEnumerator` does.
  # 
  # The enumerator can provide you some more conveinences for HTTP output - correct streaming
  # headers and a body with chunked transfer encoding.
  # 
  #     iterable_zip_body = ZipKit::OutputEnumerator.new do | streamer |
  #       streamer.write_file('big.csv') do |sink|
  #         CSV(sink) do |csv_writer|
  #           csv_writer << Person.column_names
  #           Person.all.find_each do |person|
  #             csv_writer << person.attributes.values
  #           end
  #         end
  #       end
  #     end
  # 
  # You can grab the headers one usually needs for streaming from `#streaming_http_headers`:
  # 
  #     [200, iterable_zip_body.streaming_http_headers, iterable_zip_body]
  # 
  # to bypass things like `Rack::ETag` and the nginx buffering.
  class OutputEnumerator
    DEFAULT_WRITE_BUFFER_SIZE = T.let(64 * 1024, T.untyped)

    # Creates a new OutputEnumerator enumerator. The enumerator can be read from using `each`,
    # and the creation of the ZIP is in lockstep with the caller calling `each` on the returned
    # output enumerator object. This can be used when the calling program wants to stream the
    # output of the ZIP archive and throttle that output, or split it into chunks, or use it
    # as a generator.
    # 
    # For example:
    # 
    #     # The block given to {output_enum} won't be executed immediately - rather it
    #     # will only start to execute when the caller starts to read from the output
    #     # by calling `each`
    #     body = ::ZipKit::OutputEnumerator.new(writer: CustomWriter) do |streamer|
    #       streamer.add_stored_entry(filename: 'large.tif', size: 1289894, crc32: 198210)
    #       streamer << large_file.read(1024*1024) until large_file.eof?
    #       ...
    #     end
    # 
    #     body.each do |bin_string|
    #       # Send the output somewhere, buffer it in a file etc.
    #       # The block passed into `initialize` will only start executing once `#each`
    #       # is called
    #       ...
    #     end
    # 
    # _@param_ `streamer_options` — options for Streamer, see {ZipKit::Streamer.new}
    # 
    # _@param_ `write_buffer_size` — By default all ZipKit writes are unbuffered. For output to sockets it is beneficial to bulkify those writes so that they are roughly sized to a socket buffer chunk. This object will bulkify writes for you in this way (so `each` will yield not on every call to `<<` from the Streamer but at block size boundaries or greater). Set the parameter to 0 for unbuffered writes.
    # 
    # _@param_ `blk` — a block that will receive the Streamer object when executing. The block will not be executed immediately but only once `each` is called on the OutputEnumerator
    sig { params(write_buffer_size: Integer, streamer_options: T::Hash[T.untyped, T.untyped], blk: T.untyped).void }
    def initialize(write_buffer_size: DEFAULT_WRITE_BUFFER_SIZE, **streamer_options, &blk); end

    # sord omit - no YARD return type given, using untyped
    # Executes the block given to the constructor with a {ZipKit::Streamer}
    # and passes each written chunk to the block given to the method. This allows one
    # to "take" output of the ZIP piecewise. If called without a block will return an Enumerator
    # that you can pull data from using `next`.
    # 
    # **NOTE** Because the `WriteBuffer` inside this object can reuse the buffer, it is important
    #    that the `String` that is yielded **either** gets consumed eagerly (written byte-by-byte somewhere, or `#dup`-ed)
    #    since the write buffer will clear it after your block returns. If you expand this Enumerator
    #    eagerly into an Array you might notice that a lot of the segments of your ZIP output are
    #    empty - this means that you need to duplicate them.
    sig { returns(T.untyped) }
    def each; end

    # Returns a Hash of HTTP response headers you are likely to need to have your response stream correctly.
    # This is on the {ZipKit::OutputEnumerator} class since those headers are common, independent of the
    # particular response body getting served. You might want to override the headers with your particular
    # ones - for example, specific content types are needed for files which are, technically, ZIP files
    # but are of a file format built "on top" of ZIPs - such as ODTs, [pkpass files](https://developer.apple.com/documentation/walletpasses/building_a_pass)
    # and ePubs.
    # 
    # More value, however, is in the "technical" headers this method will provide. It will take the following steps to make sure streaming works correctly.
    # 
    # * `last-modified` will be set to "now" so that the response is considered "fresh" by `Rack::ETag`. This is done so that `Rack::ETag` won't try to
    #      calculate a lax ETag value and thus won't start buffering your response out of nowhere
    # * `cache-control` will be set to `no-transform`. This is so that `Rack::Deflater` and proxies which compress responses (like gzip)
    #      are not going to try to compress your response again (and, with `Rack::Deflater` set to `sync: false`, buffer all of it to do so).
    #      It says nothing about caching, so add your own directives to it if you need them, and keep `no-transform` in there
    # * `content-encoding` will be set to `identity`. This tells the receiving browsers (or downstream proxies) that they should not attempt to
    #      open or uncompress the response before saving it or passing it onwards. Note that it does _not_ stop `Rack::Deflater`, which compresses
    #      responses with `content-encoding: identity` just the same
    # * `x-accel-buffering` will be set to `no` - this tells both nginx and the Google Cloud load balancer that the response should not be buffered
    # 
    # These header values are known to get as close as possible to guaranteeing streaming on most environments where Ruby web applications may be hosted.
    # 
    # The header names are lowercase, as Rack 3 requires. If you look headers up in the returned Hash
    # or add your own, use lowercase names too (`"content-type"`, not `"Content-Type"`).
    sig { returns(T::Hash[T.untyped, T.untyped]) }
    def self.streaming_http_headers; end

    # Returns a Hash of HTTP response headers for this particular response. This used to contain "Content-Length" for
    # presized responses, but is now effectively a no-op.
    # 
    # _@see_ `[ZipKit::OutputEnumerator.streaming_http_headers]`
    sig { returns(T::Hash[T.untyped, T.untyped]) }
    def streaming_http_headers; end

    # Returns a tuple of `headers, body` - headers are a `Hash` and the body is
    # an object that can be used as a Rack response body. This method used to accept arguments
    # but will now just ignore them.
    sig { returns(T::Array[T.untyped]) }
    def to_headers_and_rack_response_body; end
  end

  # A body wrapper that emits chunked responses, creating valid
  # Transfer-Encoding::Chunked HTTP response body. This is copied from Rack::Chunked::Body,
  # because Rack is not going to include that class after version 3.x
  # Rails has a substitute class for this inside ActionController::Streaming,
  # but that module is a private constant in the Rails codebase, and is thus
  # considered "private" from the Rails standpoint. It is not that much code to
  # carry, so we copy it into our code.
  class RackChunkedBody
    TERM = T.let("\r\n", T.untyped)
    TAIL = T.let("0\r\n", T.untyped)

    # sord duck - #each looks like a duck type, replacing with untyped
    # _@param_ `body` — the enumerable that yields bytes, usually a `OutputEnumerator`
    sig { params(body: T.untyped).void }
    def initialize(body); end

    # sord omit - no YARD return type given, using untyped
    # For each string yielded by the response body, yield
    # the element in chunked encoding - and finish off with a terminator
    sig { returns(T.untyped) }
    def each; end
  end

  module UniquifyFilename
    # sord duck - #include? looks like a duck type, replacing with untyped
    # Makes a given filename unique by appending a (n) suffix
    # between just before the filename extension. So "file.txt" gets
    # transformed into "file (1).txt". The transformation is applied
    # repeatedly as long as the generated filename is present
    # in `while_included_in` object
    # 
    # _@param_ `path` — the path to make unique
    # 
    # _@param_ `while_included_in` — an object that stores the list of already used paths. If it responds to `include_ignoring_case?` (like {ZipKit::PathSet} does) "Readme.txt" is a duplicate of "README.txt" too
    # 
    # _@return_ — the path as is, or with the suffix required to make it unique
    sig { params(path: String, while_included_in: T.untyped).returns(String) }
    def self.call(path, while_included_in); end
  end

  # Contains a file handle which can be closed once the response finishes sending.
  # It supports `to_path` so that `Rack::Sendfile` can intercept it.
  # This class is deprecated and is going to be removed in zip_kit 7.x
  # @api deprecated
  class RackTempfileBody
    TEMPFILE_NAME_PREFIX = T.let("zip-tricks-tf-body-", T.untyped)

    # sord omit - no YARD type given for "env", using untyped
    # sord duck - #each looks like a duck type, replacing with untyped
    # _@param_ `body` — the enumerable that yields bytes, usually a `OutputEnumerator`. The `body` will be read in full immediately and closed.
    sig { params(env: T.untyped, body: T.untyped).void }
    def initialize(env, body); end

    # Returns the size of the contained `Tempfile` so that a correct
    # Content-Length header can be set
    sig { returns(Integer) }
    def size; end

    # Returns the path to the `Tempfile`, so that Rack::Sendfile can send this response
    # using the downstream webserver
    sig { returns(String) }
    def to_path; end

    # Stream the file's contents if `Rack::Sendfile` isn't present.
    sig { void }
    def each; end

    # sord omit - no YARD return type given, using untyped
    sig { returns(T.untyped) }
    def flush; end

    # sord omit - no YARD type given for :tempfile, using untyped
    sig { returns(T.untyped) }
    attr_reader :tempfile
  end
end
