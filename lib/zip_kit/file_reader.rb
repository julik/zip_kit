# frozen_string_literal: true

require "stringio"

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

class ZipKit::FileReader
  require_relative "file_reader/archive"
  require_relative "file_reader/anomaly"
  require_relative "file_reader/sanity_check"
  require_relative "file_reader/anomaly_detector"
  require_relative "file_reader/stored_reader"
  require_relative "file_reader/inflating_reader"
  require_relative "file_reader/symlink_resolver"

  # Everything the reader raises because of what is in the archive is a subclass of this
  Error = Class.new(StandardError)
  ReadError = Class.new(Error)
  UnsupportedFeature = Class.new(Error)
  InvalidStructure = Class.new(ReadError)

  # Raised when an archive looks like it has been crafted to attack whoever reads it. The message
  # explains the suspected mechanism, and how to read the archive regardless.
  class SuspiciousArchive < InvalidStructure
    # @return [Anomaly] what we have found
    attr_reader :anomaly

    # @param anomaly[Anomaly] what is wrong with the archive
    def initialize(anomaly)
      @anomaly = anomaly
      message = anomaly.message
      if SanityCheck.adjustable?(anomaly.kind)
        message += " If you trust this archive, read it anyway with `validate: ZipKit::FileReader::SanityCheck.default.record(#{anomaly.kind.inspect})`"
      end
      super(message)
    end

    # @return [Symbol] the name of the anomaly, see {SanityCheck}
    def kind
      anomaly.kind
    end

    # @return [ZipEntry, nil] the offending entry, if the problem is with a specific entry
    def entry
      anomaly.entry
    end
  end

  # Raised by {SymlinkResolver} if a symlink does not lead to something inside of the archive
  class UnsafeSymlink < SuspiciousArchive
  end

  LocalHeaderPending = Class.new(Error) do
    def message
      "The compressed data offset is not available (local header has not been read)"
    end
  end
  MissingEOCD = Class.new(Error) do
    def message
      "Could not find the EOCD signature in the buffer - maybe a malformed ZIP file"
    end
  end

  private_constant :StoredReader, :InflatingReader, :AnomalyDetector

  # Represents a file within the ZIP archive being read. This is different from
  # the Entry object used in Streamer for ZIP writing, since during writing more
  # data can be kept in memory for immediate use.
  class ZipEntry
    # 3 is Unix and 19 is macOS
    UNIX_HOSTS = [3, 19].freeze

    TYPE_MASK = 0o170000
    TYPE_SYMLINK = 0o120000
    TYPE_DIRECTORY = 0o040000
    TYPE_FILE = 0o100000
    # A named pipe, a character device, a block device and a socket
    SPECIAL_TYPES = [0o010000, 0o020000, 0o060000, 0o140000].freeze
    KNOWN_TYPES = [TYPE_SYMLINK, TYPE_DIRECTORY, TYPE_FILE, *SPECIAL_TYPES].freeze

    private_constant :UNIX_HOSTS, :TYPE_MASK, :TYPE_SYMLINK, :TYPE_DIRECTORY, :TYPE_FILE, :SPECIAL_TYPES, :KNOWN_TYPES

    # @return [Integer] bit-packed version signature of the program that made the archive
    attr_accessor :made_by

    # @return [Integer] ZIP version support needed to extract this file
    attr_accessor :version_needed_to_extract

    # @return [Integer] bit-packed general purpose flags
    attr_accessor :gp_flags

    # @return [Integer] Storage mode (0 for stored, 8 for deflate)
    attr_accessor :storage_mode

    # @return [Integer] the bit-packed DOS time
    attr_accessor :dos_time

    # @return [Integer] the bit-packed DOS date
    attr_accessor :dos_date

    # @return [Integer] the CRC32 checksum of this file
    attr_accessor :crc32

    # @return [Integer] size of compressed file data in the ZIP
    attr_accessor :compressed_size

    # @return [Integer] size of the file once uncompressed
    attr_accessor :uncompressed_size

    # @return [String] the filename
    attr_accessor :filename

    # @return [Integer] disk number where this file starts
    attr_accessor :disk_number_start

    # @return [Integer] internal attributes of the file
    attr_accessor :internal_attrs

    # @return [Integer] external attributes of the file
    attr_accessor :external_attrs

    # @return [Integer] at what offset the local file header starts
    #        in your original IO object
    attr_accessor :local_file_header_offset

    # @return [String] the file comment
    attr_accessor :comment

    # @return [String, nil] the filename from the Info-ZIP Unicode path extra field, if there is one
    attr_accessor :unicode_path

    # @return [SanityCheck] what to check for when extracting the entry
    attr_writer :sanity_check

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
    # @return [StoredReader,InflatingReader] the reader for the data
    def extractor_from(from_io)
      raise UnsupportedFeature, unsupported_feature if unsupported_feature

      from_io.seek(compressed_data_offset, IO::SEEK_SET)
      reader_class = (storage_mode == 8) ? InflatingReader : StoredReader
      reader_class.new(from_io, self, AnomalyDetector.new(sanity_check))
    end

    # Tells why we can't extract the entry. This is known without reading the local headers. To refuse archives which have
    # such entries use `SanityCheck.default.raise_on(:unsupported_entry)`
    #
    # @return [String, nil] nil if we can extract it
    def unsupported_feature
      if encrypted?
        "The entry is encrypted"
      elsif storage_mode != 0 && storage_mode != 8
        "Unsupported storage mode for reading - #{storage_mode}"
      end
    end

    # Tells whether the entry is a symbolic link. The contents of such an entry is the path the link points to.
    #
    # The information about the type of the entry is only available from the central directory, so for entries
    # you get from `read_zip_straight_ahead` this is always `false`.
    #
    # @return [Boolean]
    def symlink?
      unix_type == TYPE_SYMLINK
    end

    # Tells whether the entry is a directory. We go by the trailing slash of the filename, since
    # that is what the ZIP specification prescribes and it is always available
    #
    # @return [Boolean]
    def directory?
      !symlink? && !special_file? && filename.b.end_with?("/", "\\")
    end

    # Tells whether the attributes of the entry say that it is a directory while the filename says it is a file, or
    # the other way around
    #
    # @return [Boolean]
    def ambiguous_type?
      unix_type == (directory? ? TYPE_FILE : TYPE_DIRECTORY)
    end

    # Tells whether the entry is a device, a named pipe or a socket
    #
    # @return [Boolean]
    def special_file?
      SPECIAL_TYPES.include?(unix_type)
    end

    # Tells whether the entry is a regular file - so not a directory, not a symlink, and not a special file
    #
    # @return [Boolean]
    def file?
      !directory? && !symlink? && !special_file?
    end

    # Returns the permissions of the entry, for use with `File.chmod`. This does not include the setuid, setgid
    # and sticky bits, use {#special_permissions?} to find out if there are any.
    #
    # @return [Integer, nil] the permissions, or nil if the archive does not have them
    def unix_permissions
      unix_mode & 0o777 unless unix_mode.zero?
    end

    # Tells whether the entry has the setuid, setgid or sticky bit set. An executable with setuid or setgid runs
    # with the privileges of its owner, no matter who starts it.
    #
    # @return [Boolean]
    def special_permissions?
      (unix_mode & 0o7000) != 0
    end

    # Reads where the symlink points to. This is what is in the archive verbatim and can be _anything_, including
    # an absolute path. Use {SymlinkResolver} to find out where it leads, and whether it is safe to create.
    #
    # @param from_io[#seek, #read] the IO the entry has been read from
    # @return [String] the target of the symlink, in binary encoding
    def symlink_target_from(from_io)
      raise ArgumentError, "The entry #{Anomaly.quote(filename)} is not a symlink" unless symlink?
      reader = extractor_from(from_io)
      target = "".b
      target << reader.extract(1024) until reader.eof?
      target
    end

    # @return [Integer] at what offset you should start reading
    #       for the compressed data in your original IO object
    def compressed_data_offset
      @compressed_data_offset || raise(LocalHeaderPending)
    end

    # Tells whether the compressed data offset is already known for this entry
    # @return [Boolean]
    def known_offset?
      !@compressed_data_offset.nil?
    end

    # Tells whether the entry uses a data descriptor (this is defined
    # by bit 3 in the GP flags).
    def uses_data_descriptor?
      (gp_flags & 0x0008) == 0x0008
    end

    # Tells whether the entry is encrypted (this is defined
    # by bit 0 in the GP flags). We can't extract those.
    def encrypted?
      (gp_flags & 0x0001) == 0x0001
    end

    # Sets the offset at which the compressed data for this file starts in the ZIP.
    # By default, the value will be set by the Reader for you. If you use delayed
    # reading, you need to set it by using the `get_compressed_data_offset` on the Reader:
    #
    #     entry.compressed_data_offset = reader.get_compressed_data_offset(io: file,
    #            local_file_header_offset: entry.local_header_offset)
    def compressed_data_offset=(offset)
      @compressed_data_offset = offset.to_i
    end

    private

    # The upper half of the attributes is only defined to be the Unix mode for Unix-like hosts. But there are
    # archivers which say they are on DOS and store it regardless (p7zip did), and there are programs which use it
    # without looking at the host. So for the other hosts we believe the mode if it has a valid file type.
    def unix_mode
      mode = external_attrs.to_i >> 16
      host = made_by.to_i >> 8
      (UNIX_HOSTS.include?(host) || KNOWN_TYPES.include?(mode & TYPE_MASK)) ? mode : 0
    end

    def unix_type
      unix_mode & TYPE_MASK
    end

    def sanity_check
      @sanity_check ||= SanityCheck.default
    end
  end

  # Parse an IO handle to a ZIP archive into an array of Entry objects.
  #
  # @param io[#tell, #seek, #read, #size] an IO-ish object
  # @param read_local_headers[Boolean] whether the local headers must be read upfront. When reading
  #   a locally available ZIP file this option will not have much use since the small reads from
  #   the file handle are not going to be that important. However, if you are using remote reads
  #   to decipher a ZIP file located on an HTTP server, the operation _must_ perform an HTTP
  #   request for _each entry in the ZIP file_ to determine where the actual file data starts.
  #   This, for a ZIP archive of 1000 files, will incur 1000 extra HTTP requests - which you might
  #   not want to perform upfront, or - at least - not want to perform _at once_. When the option is
  #   set to `false`, the entries
  #   will raise {LocalHeaderPending} when you attempt to access their compressed data offset in the ZIP
  #   (since the reads have not been performed yet). As a rule, this option can be left in it's
  #   default setting (`true`) unless you want to _only_ read the central directory, or you need
  #   to limit the number of HTTP requests.
  # @param validate[Symbol, SanityCheck] what to do about anomalies. `:raise` raises for the harmful ones and records the rest, `:record`
  #   only records, and `:VERY_DANGEROUSLY_IGNORE` does not look for any. Use a {SanityCheck} to choose per anomaly, or to adjust the limits
  # @raise [SuspiciousArchive] if one of the safety checks fails
  # @return [Archive] the entries within the ZIP being parsed, and the anomalies
  def read_zip_structure(io:, read_local_headers: true, validate: :raise)
    sanity_check = SanityCheck.from(validate)
    detector = AnomalyDetector.new(sanity_check)

    zip_file_size = io.size
    eocd_offset = get_eocd_offset(io, zip_file_size, detector)

    num_files, cdir_location, cdir_size, zip64_end_of_cdir_location = read_end_of_central_directory(io, eocd_offset)
    detect_hidden_central_directory(io, eocd_offset, detector) if num_files.zero?

    # The central directory has to end before the Zip64 EOCD record, or before the EOCD if there is none
    cdir_end = zip64_end_of_cdir_location || eocd_offset
    if cdir_location > cdir_end
      raise InvalidStructure, "The central directory offset #{cdir_location} is past the end of the central directory at #{cdir_end}"
    end

    log do
      "Located the central directory start at %<location>d" %
        {location: cdir_location}
    end
    detector.detect(AnomalyDetector::CENTRAL_DIRECTORY_LOCATION,
      num_entries: num_files,
      central_directory_space: cdir_end - cdir_location,
      central_directory_size: [cdir_size, cdir_end - cdir_location].min,
      standard_eocd_values: (num_files_and_central_directory_offset(io, eocd_offset) if zip64_end_of_cdir_location),
      zip64_eocd_values: ([num_files, cdir_location, cdir_size] if zip64_end_of_cdir_location))
    seek(io, cdir_location)

    # Some archives misreport the central directory size (`zipinfo` says "reported length of central
    # directory is -1 bytes too long"), so allow for an error. But do not read all the way up to the
    # EOCD: an archive can have any amount of data stuffed between the central directory and the EOCD.
    # The size it declares can be just as inflated, so do not read more than the entries could take either.
    read_size = [
      cdir_size + MAX_CENTRAL_DIRECTORY_SIZE_ERROR,
      num_files * MAX_SIZE_OF_CDIR_ENTRY + MAX_CENTRAL_DIRECTORY_SIZE_ERROR,
      cdir_end - cdir_location
    ].min
    central_directory_str = read_n(io, read_size)
    central_directory_io = StringIO.new(central_directory_str)
    log do
      "Read %<byte_size>d bytes with the central directory" %
        {byte_size: central_directory_str.bytesize}
    end

    entries = (0...num_files).map { |entry_n|
      offset_location = cdir_location + central_directory_io.tell
      log do
        "Reading the central directory entry %<entry_n>d starting at offset %<offset>d" %
          {entry_n: entry_n, offset: offset_location}
      end
      read_cdir_entry(central_directory_io)
    }

    # If the size is right too, this is where the central directory should be. A size which is merely wrong
    # leads to somewhere inside of the central directory we have just read, or to nothing in particular
    end_of_entries = cdir_location + central_directory_io.tell
    location_by_size = cdir_end - cdir_size
    look_for_second_cdir = num_files > 0 && !detector.ignores?(Anomaly::PlantedCentralDirectory)
    second_cdir_location = location_by_size if look_for_second_cdir && location_by_size >= end_of_entries && central_directory_at?(io, location_by_size, cdir_end)

    detector.detect(AnomalyDetector::CENTRAL_DIRECTORY,
      num_entries: num_files,
      central_directory_location: cdir_location,
      second_central_directory_location: second_cdir_location,
      following_signature: central_directory_io.read(4))
    detector.detect(AnomalyDetector::ENTRIES, entries: entries, central_directory_location: cdir_location)

    read_local_headers(entries, io, detector, cdir_location) if read_local_headers

    entries.each { |e| e.sanity_check = sanity_check }
    Archive.new(entries, detector.anomalies)
  end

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
  # @param io[#tell, #read, #seek] the IO-ish object to read the local file
  # headers from
  # @param validate[Symbol, SanityCheck] what to do about anomalies, see {#read_zip_structure}. What needs the central directory does
  #   not get looked at. By default several entries with the same path get recorded and do not raise: if writing a file failed and got
  #   retried ({ZipKit::Streamer#rollback!}) both attempts are going to be there, and only the central directory knows which one is good.
  # @raise [SuspiciousArchive] if one of the safety checks fails
  # @return [Archive] the entries that could be recovered before hitting EOF, and the anomalies
  def read_zip_straight_ahead(io:, validate: :raise)
    sanity_check = (validate == :raise) ? SanityCheck.default.record(:conflicting_paths) : SanityCheck.from(validate)
    detector = AnomalyDetector.new(sanity_check)

    entries, stopped_at = recover_entries(io, detector)
    detector.detect(AnomalyDetector::RECOVERED_ENTRIES,
      entries: entries,
      stopped_at: stopped_at,
      following_signature: (read_signature_at(io, stopped_at) unless detector.ignores?(Anomaly::IncompleteRecovery)))
    entries.each { |e| e.sanity_check = sanity_check }
    Archive.new(entries, detector.anomalies)
  end

  # Parse the local header entry and get the offset in the IO at which the
  # actual compressed data of the file starts within the ZIP.
  # The method will read the local header for the file, starting at the
  # given offset, and will then compute its size. That size plus the local header offset
  # given will be the compressed data offset of the entry (read starting at
  # this offset to get the data).
  #
  # @param io[#read] an IO-ish object the ZIP file can be read from
  # @return [Array<ZipEntry, Integer>] the parsed local header entry and
  # the compressed data offset
  def read_local_file_header(io:)
    local_file_header_offset = io.tell

    # Reading in bulk is cheaper - grab enough for most local headers, including
    # some headroom for the filename and extra fields. Reading the maximum possible
    # size (about 128KB) for every entry costs more than the parsing itself.
    header = io.read(LOCAL_HEADER_READ_SIZE)
    if header.nil? || header.bytesize < SIZE_OF_LOCAL_HEADER_FIXED_FIELDS
      raise ReadError, "Expected to read at least #{SIZE_OF_LOCAL_HEADER_FIXED_FIELDS} bytes of the local file header, but the IO was at the end"
    end

    signature,
      version_needed_to_extract,
      gp_flags,
      storage_mode,
      dos_time,
      dos_date,
      crc32,
      compressed_size,
      uncompressed_size,
      filename_size,
      extra_size = header.unpack(LOCAL_HEADER_FIXED_FIELDS_UNPACKSPEC)
    assert_signature_value(signature, 0x04034b50)

    # ...and if the filename and extras did not fit, read the rest
    size_of_header = SIZE_OF_LOCAL_HEADER_FIXED_FIELDS + filename_size + extra_size
    header << read_n(io, size_of_header - header.bytesize) if header.bytesize < size_of_header

    e = ZipEntry.new
    e.version_needed_to_extract = version_needed_to_extract
    e.gp_flags = gp_flags
    e.storage_mode = storage_mode
    e.dos_time = dos_time
    e.dos_date = dos_date
    e.crc32 = crc32
    e.compressed_size = compressed_size
    e.uncompressed_size = uncompressed_size

    e.filename = header.byteslice(SIZE_OF_LOCAL_HEADER_FIXED_FIELDS, filename_size)
    extra_fields_str = header.byteslice(SIZE_OF_LOCAL_HEADER_FIXED_FIELDS + filename_size, extra_size)

    # Parse out the extra fields
    extra_table = parse_out_extra_fields(extra_fields_str)

    # ...of which we really only need the Zip64 extra
    if (zip64_extra_contents = extra_table[1])
      # If the Zip64 extra is present, we let it override all
      # the values fetched from the conventional header
      zip64_extra = StringIO.new(zip64_extra_contents)
      log do
        "Will read Zip64 extra data from local header field for %<filename>s, %<size>d bytes" %
          {filename: e.filename, size: zip64_extra.size}
      end
      # Now here be dragons. The APPNOTE specifies that
      #
      # > The order of the fields in the ZIP64 extended
      # > information record is fixed, but the fields will
      # > only appear if the corresponding Local or Central
      # > directory record field is set to 0xFFFF or 0xFFFFFFFF.
      #
      # It means that before we read this stuff we need to check if the previously-read
      # values are at overflow, and only _then_ proceed to read them. Bah.
      e.uncompressed_size = read_8b(zip64_extra) if e.uncompressed_size == 0xFFFFFFFF
      e.compressed_size = read_8b(zip64_extra) if e.compressed_size == 0xFFFFFFFF
    end

    e.compressed_data_offset = local_file_header_offset + size_of_header

    e
  end

  # Get the offset in the IO at which the actual compressed data of the file
  # starts within the ZIP. The method will read the local header for the file,
  # starting at the given offset, and will then compute its size. That size plus the local
  # header offset given will be the compressed data offset of the entry
  # (read starting at this offset to get the data).
  #
  # @param io[#seek, #read] an IO-ish object the ZIP file can be read from
  # @param local_file_header_offset[Integer] absolute offset (0-based) where the
  # local file header is supposed to begin @return [Integer] absolute offset
  # (0-based) of where the compressed data begins for this file within the ZIP
  def get_compressed_data_offset(io:, local_file_header_offset:)
    seek(io, local_file_header_offset)
    entry_recovered_from_local_file_header = read_local_file_header(io: io)
    entry_recovered_from_local_file_header.compressed_data_offset
  end

  # Parse an IO handle to a ZIP archive into an array of Entry objects, reading from the end
  # of the IO object.
  #
  # @see #read_zip_structure
  # @param options[Hash] any options the instance method of the same name accepts
  # @return [Array<ZipEntry>] an array of entries within the ZIP being parsed
  def self.read_zip_structure(**options)
    new.read_zip_structure(**options)
  end

  # Parse an IO handle to a ZIP archive into an array of Entry objects, reading from the start of
  # the file and parsing local file headers one-by-one
  #
  # @see #read_zip_straight_ahead
  # @param options[Hash] any options the instance method of the same name accepts
  # @return [Array<ZipEntry>] an array of entries within the ZIP being parsed
  def self.read_zip_straight_ahead(**options)
    new.read_zip_straight_ahead(**options)
  end

  private

  def recover_entries(io, detector)
    entries = []
    next_local_header_offset = io.tell
    loop do
      cur_offset = io.tell
      entry = read_local_file_header(io: io)
      if entry.uses_data_descriptor?
        raise UnsupportedFeature, "The local file header at #{cur_offset} uses \
                                  a data descriptor and the start of next entry \
                                  cannot be found"
      end
      entries << entry
      # Finding out once is enough if it does not raise
      detector.detect([Anomaly::TooManyEntries], num_entries: entries.length) if detector.anomalies.empty?
      next_local_header_offset = entry.compressed_data_offset + entry.compressed_size
      log do
        "Recovered a local file file header at offset %<cur_offset>d, seeking to the next at %<header_offset>d" %
          {cur_offset: cur_offset, header_offset: next_local_header_offset}
      end
      seek(io, next_local_header_offset) # Seek to the next entry, and raise if seek is impossible
    end
  rescue SuspiciousArchive
    raise
  rescue ReadError, RangeError # RangeError is raised if offset exceeds int32/int64 range
    log do
      "Got a read/seek error after reaching %<cur_offset>d, no more entries can be recovered" %
        {cur_offset: cur_offset}
    end
    [entries, next_local_header_offset]
  end

  def read_signature_at(io, offset)
    io.seek(offset, IO::SEEK_SET)
    io.read(4)
  rescue ReadError, RangeError, SystemCallError
    nil # The size of a damaged entry can lead to an offset which can't exist
  end

  def read_local_headers(entries, io, detector, cdir_location)
    # In the order they are in the archive, so that we can stop at the first overlap instead of reading
    # up to 128 KB of filename and extra field for every one of the overlapping entries
    furthest = nil
    entries.sort_by(&:local_file_header_offset).each do |entry|
      log do
        "Reading the local header for entry %<filename>s at offset %<offset>d" %
          {filename: entry.filename, offset: entry.local_file_header_offset}
      end
      begin
        seek(io, entry.local_file_header_offset)
        local_header = read_local_file_header(io: io)
      rescue ReadError, RangeError => e # RangeError is raised if offset exceeds int32/int64 range
        detector.detect(AnomalyDetector::MISSING_LOCAL_HEADER, entry: entry, error: e)
        next
      end
      entry.compressed_data_offset = local_header.compressed_data_offset

      detector.detect(AnomalyDetector::LOCAL_HEADER,
        entry: entry,
        local_header: local_header,
        entries: [furthest, entry].compact,
        central_directory_location: cdir_location)
      furthest = [furthest, entry].compact.max_by { |e| Anomaly::OverlappingEntries.end_of(e) }
    end
  end

  def skip_ahead_2(io)
    skip_ahead_n(io, 2)
  end

  def skip_ahead_4(io)
    skip_ahead_n(io, 4)
  end

  def skip_ahead_8(io)
    skip_ahead_n(io, 8)
  end

  def seek(io, absolute_pos)
    io.seek(absolute_pos, IO::SEEK_SET)
    unless absolute_pos == io.tell
      raise ReadError,
        "Expected to seek to #{absolute_pos} but only \
             got to #{io.tell}"
    end
    nil
  rescue RangeError # The offset does not fit into an int64
    raise ReadError, "Cannot seek to #{absolute_pos}"
  end

  def assert_signature(io, signature_magic_number)
    assert_signature_value(read_4b(io), signature_magic_number)
  end

  def assert_signature_value(readback, signature_magic_number)
    if readback != signature_magic_number
      expected = "0x0" + signature_magic_number.to_s(16)
      actual = "0x0" + readback.to_s(16)
      raise InvalidStructure, "Expected signature #{expected}, but read #{actual}"
    end
  end

  def skip_ahead_n(io, n)
    pos_before = io.tell
    io.seek(io.tell + n, IO::SEEK_SET)
    pos_after = io.tell
    delta = pos_after - pos_before
    unless delta == n
      raise ReadError, "Expected to seek #{n} bytes ahead, but could \
                        only seek #{delta} bytes ahead"
    end
    nil
  end

  def read_n(io, n_bytes)
    io.read(n_bytes).tap do |d|
      raise ReadError, "Expected to read #{n_bytes} bytes, but the IO was at the end" if d.nil?
      unless d.bytesize == n_bytes
        raise ReadError, "Expected to read #{n_bytes} bytes, \
                          read #{d.bytesize}"
      end
    end
  end

  def read_2b(io)
    read_n(io, 2).unpack(C_UINT2).shift
  end

  def read_4b(io)
    read_n(io, 4).unpack(C_UINT4).shift
  end

  def read_8b(io)
    read_n(io, 8).unpack(C_UINT8).shift
  end

  def read_cdir_entry(io)
    # read_cdir_entry is too high. [45.66/15]
    signature,
      made_by,
      version_needed_to_extract,
      gp_flags,
      storage_mode,
      dos_time,
      dos_date,
      crc32,
      compressed_size,
      uncompressed_size,
      filename_size,
      extra_size,
      comment_len,
      disk_number_start,
      internal_attrs,
      external_attrs,
      local_file_header_offset = read_n(io, SIZE_OF_CDIR_ENTRY_FIXED_FIELDS).unpack(CDIR_ENTRY_FIXED_FIELDS_UNPACKSPEC)
    assert_signature_value(signature, 0x02014b50)

    ZipEntry.new.tap do |e|
      e.made_by = made_by
      e.version_needed_to_extract = version_needed_to_extract
      e.gp_flags = gp_flags
      e.storage_mode = storage_mode
      e.dos_time = dos_time
      e.dos_date = dos_date
      e.crc32 = crc32
      e.compressed_size = compressed_size
      e.uncompressed_size = uncompressed_size
      e.disk_number_start = disk_number_start
      e.internal_attrs = internal_attrs
      e.external_attrs = external_attrs
      e.local_file_header_offset = local_file_header_offset
      e.filename = read_n(io, filename_size)

      # Extra fields
      extras = read_n(io, extra_size)
      # Comment
      e.comment = read_n(io, comment_len)

      # Parse out the extra fields
      extra_table = parse_out_extra_fields(extras)

      # The Unicode path is prefixed with the version and the CRC32 of the standard filename
      e.unicode_path = extra_table[0x7075].byteslice(5..-1) if extra_table[0x7075]

      # ...and the Zip64 extra
      if zip64_extra_contents ||= extra_table[1]
        # If the Zip64 extra is present, we let it override all
        # the values fetched from the conventional header
        zip64_extra = StringIO.new(zip64_extra_contents)
        log do
          "Will read Zip64 extra data for %<filename>s, %<size>d bytes" %
            {filename: e.filename, size: zip64_extra.size}
        end
        # Now here be dragons. The APPNOTE specifies that
        #
        # > The order of the fields in the ZIP64 extended
        # > information record is fixed, but the fields will
        # > only appear if the corresponding Local or Central
        # > directory record field is set to 0xFFFF or 0xFFFFFFFF.
        #
        # It means that before we read this stuff we need to check if the previously-read
        # values are at overflow, and only _then_ proceed to read them. Bah.
        e.uncompressed_size = read_8b(zip64_extra) if e.uncompressed_size == 0xFFFFFFFF
        e.compressed_size = read_8b(zip64_extra) if e.compressed_size == 0xFFFFFFFF
        e.local_file_header_offset = read_8b(zip64_extra) if e.local_file_header_offset == 0xFFFFFFFF
        # Disk number comes last and we can skip it anyway, since we do
        # not support multi-disk archives
      end
    end
  end

  def get_eocd_offset(file_io, zip_file_size, detector)
    # Start reading from the _comment_ of the zip file (from the very end).
    # The maximum size of the comment is 0xFFFF (what fits in 2 bytes)
    implied_position_of_eocd_record = zip_file_size - MAX_END_OF_CENTRAL_DIRECTORY_RECORD_SIZE
    implied_position_of_eocd_record = 0 if implied_position_of_eocd_record < 0

    # Use a soft seek (we might not be able to get as far behind in the IO as we want)
    # and a soft read (we might not be able to read as many bytes as we want)
    file_io.seek(implied_position_of_eocd_record, IO::SEEK_SET)
    str_containing_eocd_record = file_io.read(MAX_END_OF_CENTRAL_DIRECTORY_RECORD_SIZE)
    raise MissingEOCD if str_containing_eocd_record.nil? # Empty IO
    eocd_offsets = locate_eocd_signatures(str_containing_eocd_record).map { |idx| implied_position_of_eocd_record + idx }

    eocd_offset =
      if eocd_offsets.empty?
        find_damaged_eocd_offset(file_io, str_containing_eocd_record, implied_position_of_eocd_record, detector)
      else
        pick_eocd_offset(file_io, eocd_offsets, detector)
      end
    log do
      "Found EOCD signature at offset %<offset>d" % {offset: eocd_offset}
    end

    eocd_offset
  end

  # An archive stored inside of this one has an EOCD record too, and if its comment size happens to match we will
  # find that one first. But its offsets count from the start of the inner archive, so it leads nowhere.
  def pick_eocd_offset(io, eocd_offsets, detector)
    return eocd_offsets.first if eocd_offsets.one?

    # There can be thousands of these in a crafted archive, and checking them takes reads
    usable = eocd_offsets.first(MAX_EOCD_CANDIDATES).select { |offset| eocd_leads_to_central_directory?(io, offset) }
    detector.detect(AnomalyDetector::END_OF_ARCHIVE, eocd_offsets: eocd_offsets, usable_eocd_offsets: usable, max_eocd_candidates: MAX_EOCD_CANDIDATES)
    usable.first || eocd_offsets.first
  end

  # Without a comment of the right size the signature alone proves nothing, so only accept
  # a record which leads to a central directory
  def find_damaged_eocd_offset(io, tail, tail_offset, detector)
    # With Zip64 a record can lead to a central directory even if all but its signature is missing
    signature_offsets = all_indices_of_substr_in_str([0x06054b50].pack("V"), tail).map { |idx| tail_offset + idx }
    eocd_offsets = signature_offsets.select { |offset| offset + SIZE_OF_USABLE_EOCD_RECORD <= tail_offset + tail.bytesize }
    usable = eocd_offsets.last(MAX_EOCD_CANDIDATES).select { |offset| eocd_leads_to_central_directory?(io, offset) }
    raise MissingEOCD if usable.empty?

    eocd_offset = usable.last
    # The offsets in an archive which got appended to another one count from its own start, so its record leads nowhere.
    # Picking the first archive then would be a guess
    if signature_offsets.last > eocd_offset
      raise InvalidStructure, "The end of central directory record at offset #{eocd_offset} is followed by another one at #{signature_offsets.last}, " \
        "which does not lead to a central directory. These are likely several archives glued together"
    end

    after_fixed_fields = eocd_offset - tail_offset + SIZE_OF_USABLE_EOCD_RECORD
    # Archives stored inside of this one have EOCD records too, and there can be hundreds of them (think Word documents).
    # Those are all in front of the central directory
    _num_files, cdir_location = read_end_of_central_directory(io, eocd_offset)
    detector.detect(AnomalyDetector::DAMAGED_END_OF_ARCHIVE,
      eocd_offsets: eocd_offsets.select { |offset| offset >= cdir_location },
      usable_eocd_offsets: usable,
      max_eocd_candidates: MAX_EOCD_CANDIDATES,
      declared_comment_size: tail.unpack1("@#{after_fixed_fields}v"),
      actual_comment_size: tail.bytesize - after_fixed_fields - 2)
    eocd_offset
  end

  # If the archive says it is empty then it is, and everything in front of the EOCD record is filler. We only tell that there
  # may have been files once
  def detect_hidden_central_directory(io, eocd_offset, detector)
    return if eocd_offset.zero? || detector.ignores?(Anomaly::HiddenCentralDirectory)

    preceding_offset = [eocd_offset - MAX_END_OF_CENTRAL_DIRECTORY_RECORD_SIZE, 0].max
    seek(io, preceding_offset)
    preceding = read_n(io, eocd_offset - preceding_offset)
    eocd_offsets = all_indices_of_substr_in_str([0x06054b50].pack("V"), preceding).map { |idx| preceding_offset + idx }
    hidden_eocd_offset = eocd_offsets.last(MAX_EOCD_CANDIDATES).reverse.find do |offset|
      eocd_leads_to_central_directory?(io, offset) && read_end_of_central_directory(io, offset).first > 0
    end
    detector.detect(AnomalyDetector::EMPTY_ARCHIVE, hidden_eocd_offset: hidden_eocd_offset)
  end

  # The last value is the offset of the Zip64 EOCD record, or nil if there is none
  def read_end_of_central_directory(io, eocd_offset)
    zip64_eocd_offset = get_zip64_eocd_location(io, eocd_offset)
    num_files, cdir_location, cdir_size =
      if zip64_eocd_offset
        num_files_and_central_directory_offset_zip64(io, zip64_eocd_offset, eocd_offset)
      else
        num_files_and_central_directory_offset(io, eocd_offset)
      end
    [num_files, cdir_location, cdir_size, zip64_eocd_offset]
  end

  def eocd_leads_to_central_directory?(io, eocd_offset)
    num_files, cdir_location, _cdir_size, zip64_eocd_offset = read_end_of_central_directory(io, eocd_offset)
    cdir_end = zip64_eocd_offset || eocd_offset
    return cdir_location == cdir_end if num_files.zero?
    central_directory_at?(io, cdir_location, cdir_end)
  rescue ReadError, UnsupportedFeature
    false
  end

  # Tells whether there is a central directory entry at the offset, which leads to an actual local header
  def central_directory_at?(io, offset, cdir_end)
    return false if offset + SIZE_OF_CDIR_ENTRY_FIXED_FIELDS > cdir_end
    seek(io, offset)
    entry = read_cdir_entry(StringIO.new(read_n(io, [MAX_SIZE_OF_CDIR_ENTRY, cdir_end - offset].min)))
    seek(io, entry.local_file_header_offset)
    assert_signature(io, 0x04034b50)
    true
  rescue ReadError
    false
  end

  def all_indices_of_substr_in_str(of_substring, in_string)
    last_i = 0
    found_at_indices = []
    while (last_i = in_string.index(of_substring, last_i))
      found_at_indices << last_i
      last_i += of_substring.bytesize
    end
    found_at_indices
  end

  # We have to scan the maximum possible number
  # of bytes that the EOCD can theoretically occupy including the comment after it,
  # and we have to find a combination of:
  #   [EOCD signature, <some ZIP medatata>, comment byte size, comment of size]
  # at the end. To do so, we first find all indices of the signature in the trailer
  # string, and then check whether the bytestring starting at the signature and
  # ending at the end of string satisfies that given pattern.
  def locate_eocd_signatures(in_str)
    eocd_signature_str = [0x06054b50].pack("V")
    minimum_record_size = 22
    comment_size_offset = 20
    all_indices_of_substr_in_str(eocd_signature_str, in_str).select do |check_at|
      # Now we check if the record ends with the combination
      # of the comment size and an arbitrary byte string of that size.
      # If it does - we found our match. A record cut short by the end of the string can never match.
      comment_size_available = in_str.bytesize - check_at - minimum_record_size
      comment_size_available >= 0 && in_str.unpack1("@#{check_at + comment_size_offset}v") == comment_size_available
    end
  end

  # Find the Zip64 EOCD locator segment offset. Do this by seeking backwards from the
  # EOCD record in the archive by fixed offsets
  #          get_zip64_eocd_location is too high. [15.17/15]
  def get_zip64_eocd_location(file_io, eocd_offset)
    zip64_eocd_loc_offset = eocd_offset
    zip64_eocd_loc_offset -= 4 # The signature
    zip64_eocd_loc_offset -= 4 # Which disk has the Zip64 end of central directory record
    zip64_eocd_loc_offset -= 8 # Offset of the zip64 central directory record
    zip64_eocd_loc_offset -= 4 # Total number of disks

    log do
      "Will look for the Zip64 EOCD locator signature at offset %<offset>d" %
        {offset: zip64_eocd_loc_offset}
    end

    # If the offset is negative there is certainly no Zip64 EOCD locator here
    return unless zip64_eocd_loc_offset >= 0

    file_io.seek(zip64_eocd_loc_offset, IO::SEEK_SET)
    assert_signature(file_io, 0x07064b50)

    log do
      "Found Zip64 EOCD locator at offset %<offset>d" % {offset: zip64_eocd_loc_offset}
    end

    disk_num = read_4b(file_io) # number of the disk
    raise UnsupportedFeature, "The archive spans multiple disks" if disk_num != 0
    read_8b(file_io)
  rescue ReadError
    nil
  end

  #          num_files_and_central_directory_offset_zip64 is too high. [21.12/15]
  def num_files_and_central_directory_offset_zip64(io, zip64_end_of_cdir_location, eocd_offset)
    # The record has to end before the Zip64 EOCD locator, which is 20 bytes long and sits right before the EOCD
    zip64_eocd_locator_offset = eocd_offset - 20
    if zip64_end_of_cdir_location > zip64_eocd_locator_offset
      raise InvalidStructure, "The Zip64 EOCD record offset #{zip64_end_of_cdir_location} is past the Zip64 EOCD locator"
    end
    seek(io, zip64_end_of_cdir_location)

    assert_signature(io, 0x06064b50)

    zip64_eocdr_size = read_8b(io)
    if zip64_eocdr_size > zip64_eocd_locator_offset - io.tell
      raise InvalidStructure, "The Zip64 EOCD record size #{zip64_eocdr_size} does not fit in front of the Zip64 EOCD locator"
    end
    if zip64_eocdr_size < SIZE_OF_USABLE_ZIP64_EOCD_RECORD
      raise InvalidStructure, "The Zip64 EOCD record size #{zip64_eocdr_size} is too small"
    end
    # The record can claim to take up the entire archive, so only read the fields we need
    zip64_eocdr = read_n(io, SIZE_OF_USABLE_ZIP64_EOCD_RECORD)
    zip64_eocdr = StringIO.new(zip64_eocdr)
    skip_ahead_2(zip64_eocdr) # version made by
    skip_ahead_2(zip64_eocdr) # version needed to extract

    disk_n = read_4b(zip64_eocdr) # number of this disk
    disk_n_with_eocdr = read_4b(zip64_eocdr) # number of the disk with the EOCDR
    raise UnsupportedFeature, "The archive spans multiple disks" if disk_n != disk_n_with_eocdr

    num_files_this_disk = read_8b(zip64_eocdr) # number of files on this disk
    num_files_total = read_8b(zip64_eocdr) # files total in the central directory

    raise UnsupportedFeature, "The archive spans multiple disks" if num_files_this_disk != num_files_total

    log do
      "Zip64 EOCD record states there are %<amount>d files in the archive" %
        {amount: num_files_total}
    end

    central_dir_size = read_8b(zip64_eocdr) # Size of the central directory
    central_dir_offset = read_8b(zip64_eocdr) # Where the central directory starts

    [num_files_total, central_dir_offset, central_dir_size]
  end

  C_UINT4 = "V"
  C_UINT2 = "v"
  C_UINT8 = "Q<"

  # The fixed-size fields get unpacked in one go, instead of one `read` and `unpack` per field.
  # Signature, version needed, gp flags, storage mode, DOS time and date, CRC32, both sizes and
  # the filename and extra field lengths
  LOCAL_HEADER_FIXED_FIELDS_UNPACKSPEC = "VvvvvvVVVvv"
  SIZE_OF_LOCAL_HEADER_FIXED_FIELDS = 30
  # Same as the local header, but with "made by" after the signature and the comment length,
  # disk number, internal and external attributes and the local header offset at the end
  CDIR_ENTRY_FIXED_FIELDS_UNPACKSPEC = "VvvvvvvVVVvvvvvVV"
  SIZE_OF_CDIR_ENTRY_FIXED_FIELDS = 46
  # ...plus the filename, the extra field and the comment
  MAX_SIZE_OF_CDIR_ENTRY = SIZE_OF_CDIR_ENTRY_FIXED_FIELDS + (3 * 0xFFFF)

  # To prevent too many tiny reads, read the maximum possible size of end of
  # central directory record upfront (all the fixed fields + at most 0xFFFF
  # bytes of the archive comment)
  MAX_END_OF_CENTRAL_DIRECTORY_RECORD_SIZE = 4 + # Offset of the start of central directory
    4 + # Size of the central directory
    2 + # Number of files in the cdir
    4 + # End-of-central-directory signature
    2 + # Number of this disk
    2 + # Number of disk with the start of cdir
    2 + # Number of files in the cdir of this disk
    2 + # The comment size
    0xFFFF # Maximum comment size

  # How many of the possible EOCD records to look at, if there is more than one
  MAX_EOCD_CANDIDATES = 16

  # How many bytes more than the declared central directory size we are willing to read
  MAX_CENTRAL_DIRECTORY_SIZE_ERROR = 0xFFFF

  # How much to read upfront for a local file header. Filenames and extra fields rarely
  # take more than a few hundred bytes, the rest gets read separately if needed
  LOCAL_HEADER_READ_SIZE = 4 * 1024

  # The header of a single extra field record, which precedes its payload
  SIZE_OF_EXTRA_FIELD_RECORD_HEADER = 2 + # Header ID
    2 # Size of the record payload

  SIZE_OF_USABLE_EOCD_RECORD = 4 + # Signature
    2 + # Number of this disk
    2 + # Number of the disk with the EOCD record
    2 + # Number of entries in the central directory of this disk
    2 + # Number of entries in the central directory total
    4 + # Size of the central directory
    4 # Start of the central directory offset

  # What follows the signature and the record size
  SIZE_OF_USABLE_ZIP64_EOCD_RECORD = 2 + # Version made by
    2 + # Version needed to extract
    4 + # Number of this disk
    4 + # Number of the disk with the EOCD record
    8 + # Number of entries in the central directory of this disk
    8 + # Number of entries in the central directory total
    8 + # Size of the central directory
    8 # Start of the central directory offset

  def num_files_and_central_directory_offset(file_io, eocd_offset)
    seek(file_io, eocd_offset)

    # The size of the EOCD record is known upfront, so use a strict read
    eocd_record_str = read_n(file_io, SIZE_OF_USABLE_EOCD_RECORD)
    io = StringIO.new(eocd_record_str)

    assert_signature(io, 0x06054b50)
    skip_ahead_2(io) # number_of_this_disk
    skip_ahead_2(io) # number of the disk with the EOCD record
    skip_ahead_2(io) # number of entries in the central directory of this disk
    num_files = read_2b(io) # number of entries in the central directory total
    cdir_size = read_4b(io) # size of the central directory
    cdir_offset = read_4b(io) # start of central directorty offset
    [num_files, cdir_offset, cdir_size]
  end

  private_constant :C_UINT4, :C_UINT2, :C_UINT8, :MAX_END_OF_CENTRAL_DIRECTORY_RECORD_SIZE,
    :LOCAL_HEADER_FIXED_FIELDS_UNPACKSPEC, :SIZE_OF_LOCAL_HEADER_FIXED_FIELDS,
    :CDIR_ENTRY_FIXED_FIELDS_UNPACKSPEC, :SIZE_OF_CDIR_ENTRY_FIXED_FIELDS, :MAX_SIZE_OF_CDIR_ENTRY,
    :LOCAL_HEADER_READ_SIZE, :SIZE_OF_USABLE_EOCD_RECORD, :SIZE_OF_USABLE_ZIP64_EOCD_RECORD, :MAX_CENTRAL_DIRECTORY_SIZE_ERROR, :MAX_EOCD_CANDIDATES,
    :SIZE_OF_EXTRA_FIELD_RECORD_HEADER

  # Is provided as a stub to be overridden in a subclass if you need it. Will report
  # during various stages of reading. The log message is contained in the return value
  # of `yield` in the method (the log messages are lazy-evaluated).
  def log
    # The most minimal implementation for the method is just this:
    # $stderr.puts(yield)
  end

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
  def parse_out_extra_fields(extra_fields_str)
    extra_table = {}
    extras_buf = StringIO.new(extra_fields_str)
    while (bytes_left = extras_buf.size - extras_buf.pos) >= SIZE_OF_EXTRA_FIELD_RECORD_HEADER
      extra_id = read_2b(extras_buf)
      extra_size = read_2b(extras_buf)

      payload_bytes_left = bytes_left - SIZE_OF_EXTRA_FIELD_RECORD_HEADER
      if extra_size > payload_bytes_left
        log do
          "Extra field 0x%04X declares %d bytes of data but only %d bytes of the extra field remain - ignoring the last %d bytes" %
            [extra_id, extra_size, payload_bytes_left, bytes_left]
        end
        break
      end

      extra_contents = read_n(extras_buf, extra_size)

      # Header ID 0 is not assigned to anything in APPNOTE 4.5.2, and the IDs that are
      # assigned are all non-zero - so a record with that ID is alignment padding rather
      # than something we could ever want to look up.
      if extra_id == 0
        log { "Skipping %d bytes of padding in the extra field" % (SIZE_OF_EXTRA_FIELD_RECORD_HEADER + extra_size) }
        next
      end

      extra_table[extra_id] = extra_contents
    end

    if (trailing_bytes = extras_buf.size - extras_buf.pos) > 0 && trailing_bytes < SIZE_OF_EXTRA_FIELD_RECORD_HEADER
      log { "Ignoring %d trailing bytes of the extra field, too few for an extra field record header" % trailing_bytes }
    end

    extra_table
  end
end
