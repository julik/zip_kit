# frozen_string_literal: true

# Detects archives whose _structure_ has been crafted to derail the reader, or the code which extracts the entries.
# See {ZipKit::FileReader::Validation} for the options. Whatever is unusual but does not affect us gets
# reported as an {ZipKit::FileReader::Anomaly} instead.
class ZipKit::FileReader::StructureChecks
  # Deflate can output at most 258 bytes per 2 bits of input (a match of maximum length, where both the length
  # and the distance have a 1-bit code), see https://zlib.net/zlib_tech.html
  MAX_DEFLATE_RATIO = 1032

  # The fixed-size fields of a local header. The filename and the extra field add to that, but their
  # sizes in the local header can differ from the ones in the central directory
  MIN_LOCAL_HEADER_SIZE = 30

  # The fixed-size fields of a central directory entry
  MIN_CDIR_ENTRY_SIZE = 46

  CDIR_ENTRY_SIGNATURE = [0x02014b50].pack("V").freeze

  MAX_INSPECTED_FILENAME_SIZE = 128

  private_constant :CDIR_ENTRY_SIGNATURE, :MIN_LOCAL_HEADER_SIZE, :MIN_CDIR_ENTRY_SIZE, :MAX_INSPECTED_FILENAME_SIZE

  # @param validation[ZipKit::FileReader::Validation]
  # @param report[ZipKit::FileReader::AnomalyReport]
  def initialize(validation, report)
    @validation = validation
    @report = report
  end

  # Checks the number of entries before any of them get parsed
  def check_entry_count!(num_entries, cdir_size_available)
    check_max_entries!(num_entries)

    if @validation.check?(:central_directory) && num_entries * MIN_CDIR_ENTRY_SIZE > cdir_size_available
      flag! :central_directory, "The archive declares #{num_entries} entries, but the #{cdir_size_available} bytes of its central directory " \
        "cannot hold that many. The entry count is likely spoofed to make readers allocate memory for entries which do not exist."
    end
  end

  # Checks the size of the central directory before it gets read into memory
  def check_central_directory_size!(cdir_size)
    max_size = @validation.limit(:max_central_directory_size)
    return unless max_size && cdir_size > max_size
    flag! :max_central_directory_size, "The central directory takes up #{cdir_size} bytes, and the limit is #{max_size}. " \
      "All of it has to be read into memory, so an excessively large one can exhaust the memory of the reader."
  end

  # Checks the number of entries against the limit
  def check_max_entries!(num_entries)
    max_entries = @validation.limit(:max_entries)
    return unless max_entries && num_entries > max_entries
    flag! :max_entries, "The archive has at least #{num_entries} entries, and the limit is #{max_entries}. " \
      "An archive with lots of tiny entries can exhaust the memory of the reader, or the inodes of the disk it gets unpacked to."
  end

  # An archive can legitimately contain something which resembles an end of central directory record, for example when
  # it has another archive stored inside. But if several of them lead to a central directory it can't be an accident.
  #
  # @param offsets[Array<Integer>] the offsets of all the records found
  # @param usable_offsets[Array<Integer>] the offsets of those which lead to a central directory
  def check_eocd_candidates!(offsets, usable_offsets)
    if usable_offsets.length > 1 && @validation.check?(:central_directory)
      flag! :central_directory, "The archive has several end of central directory records, at offsets #{usable_offsets.join(", ")}, " \
        "and every one of them leads to a central directory. This archive is deliberately made of several " \
        "archives, so that the files you get are not the files somebody else got when they inspected it."
    end
    @report.add(:multiple_eocd_records) { "There are #{offsets.length} possible end of central directory records, at offsets #{offsets.first(8).join(", ")}" }
  end

  # Compares the Zip64 EOCD record and the standard one. We always use the Zip64 one. Every argument is an Array of
  # the number of entries, and the offset and size of the central directory.
  def compare_zip64_eocd(standard_values, zip64_values)
    names = ["number of entries", "central directory offset", "central directory size"]
    overflow_values = [0xFFFF, 0xFFFFFFFF, 0xFFFFFFFF]
    names.zip(standard_values, zip64_values, overflow_values) do |name, standard, zip64, overflow|
      next if standard == overflow || standard == zip64
      @report.add(:zip64_eocd_mismatch) do
        "The #{name} is #{standard} in the end of central directory record, but #{zip64} in its Zip64 counterpart, which is what we use"
      end
    end
  end

  # Checks what follows the last of the central directory entries
  def check_end_of_central_directory(num_entries, next_signature)
    return unless next_signature == CDIR_ENTRY_SIGNATURE
    @report.add(:excess_central_directory_entries) do
      "The central directory continues after the #{num_entries} entries the archive declares, and we do not read any further. " \
        "Some programs only store the lower 16 bits of the entry count if there are more than 65535 entries"
    end
  end

  # Gets called when there is a second central directory, complete with entries which are in the archive
  def flag_second_central_directory!(cdir_location, second_cdir_location)
    return unless @validation.check?(:central_directory)
    flag! :central_directory, "The archive has two central directories, both with entries which lead to files in the archive. The one at offset #{cdir_location} " \
      "is where the archive says it should be, but the one at #{second_cdir_location} is where it should be going by its size. The first one is likely planted, " \
      "for example inside of the contents of a file, so that you get other files than the ones the archive appears to contain."
  end

  # Performs all the checks which only need the central directory
  def check_entries!(entries, cdir_location)
    compare_unicode_paths(entries)
    check_declared_sizes!(entries)
    # Without the local headers we do not know where the data starts, but we do know the least amount of space
    # an entry takes. That already gives away most overlaps - and before we do one read per entry.
    check_positions!(entries, cdir_location) { |e| e.local_file_header_offset + MIN_LOCAL_HEADER_SIZE + e.compressed_size }
    check_expansion!(entries)
  end

  # Checks that the entries do not overlap. Goes through the entries in the order they are in the archive, and stops at
  # the first overlap - so it is fine to read from the archive to find out where an entry ends.
  #
  # @yieldparam entry[ZipKit::FileReader::ZipEntry]
  # @yieldreturn [Integer] the offset where the entry ends
  def check_positions!(entries, cdir_location)
    preceding = nil
    preceding_end = 0
    entries.sort_by(&:local_file_header_offset).each do |e|
      entry_end = yield(e)
      check_overlap!(e, entry_end, preceding, preceding_end, cdir_location) if @validation.check?(:overlaps)
      preceding = e
      preceding_end = entry_end
    end
  end

  # Checks that the declared sizes are possible
  def check_declared_sizes!(entries)
    return unless @validation.check?(:sizes)
    entries.each { |e| check_declared_size!(e) }
  end

  # Checks that the archive does not expand into too much data
  def check_expansion!(entries)
    entries.each do |e|
      check_ratio!(e.compressed_size, e.uncompressed_size, "The entry #{name_of(e)}", e) if ratio_suspicious?(e.compressed_size, e.uncompressed_size)
    end

    compressed = entries.sum(&:compressed_size)
    uncompressed = entries.sum(&:uncompressed_size)
    check_ratio!(compressed, uncompressed, "The archive", nil) if ratio_suspicious?(compressed, uncompressed)

    max_total = @validation.limit(:max_total_uncompressed_size)
    if max_total && uncompressed > max_total
      flag! :max_total_uncompressed_size, "The archive declares #{uncompressed} bytes of uncompressed data, and the limit is #{max_total}. " \
        "Unpacking it could fill up the disk or the memory."
    end
  end

  # Compares the local header of an entry with its central directory entry. We only use the latter.
  def compare_local_header(entry, local)
    compare_header_field(entry, "filename", inspect_name(entry.filename), inspect_name(local.filename)) if entry.filename != local.filename
    compare_header_field(entry, "storage mode", entry.storage_mode, local.storage_mode)

    # With a data descriptor the sizes are not known when the local header gets written
    return if local.uses_data_descriptor?
    compare_header_field(entry, "compressed size", entry.compressed_size, local.compressed_size)
    compare_header_field(entry, "uncompressed size", entry.uncompressed_size, local.uncompressed_size)
  end

  private

  def compare_unicode_paths(entries)
    entries.each do |e|
      # If the standard filename is in a legacy encoding the two are expected to differ
      next if e.unicode_path.nil? || !e.filename.ascii_only? || e.unicode_path == e.filename.b
      @report.add(:unicode_path_mismatch, e) do
        "The entry #{name_of(e)} is called #{inspect_name(e.unicode_path)} in its Unicode path extra field, which we do not use"
      end
    end
  end

  def check_declared_size!(entry)
    # Encryption adds a header to the data, so a stored entry gets larger
    if entry.storage_mode == 0 && !encrypted?(entry) && entry.compressed_size != entry.uncompressed_size
      flag! :sizes, "The entry #{name_of(entry)} is stored without compression, but declares #{entry.compressed_size} bytes of compressed data " \
        "and #{entry.uncompressed_size} bytes of uncompressed data. The two must be equal. A spoofed size is used to get past size limits, " \
        "or to make the reader allocate memory for data which does not exist.", entry
    end

    if entry.storage_mode == 8 && entry.uncompressed_size > entry.compressed_size * MAX_DEFLATE_RATIO
      flag! :sizes, "The entry #{name_of(entry)} declares #{entry.uncompressed_size} bytes of uncompressed data, but its #{entry.compressed_size} bytes " \
        "of deflated data can inflate to at most #{entry.compressed_size * MAX_DEFLATE_RATIO}. The size is likely spoofed to make " \
        "the reader allocate memory or disk space for data which does not exist.", entry
    end
  end

  def ratio_suspicious?(compressed_size, uncompressed_size)
    max_ratio = @validation.limit(:max_compression_ratio)
    max_ratio && uncompressed_size > @validation.limit(:compression_ratio_threshold).to_i && uncompressed_size > compressed_size * max_ratio
  end

  def check_ratio!(compressed_size, uncompressed_size, subject, entry)
    flag! :max_compression_ratio, "#{subject} expands from #{compressed_size} to #{uncompressed_size} bytes, " \
      "which is more than #{@validation.limit(:max_compression_ratio)} times its compressed size. This is likely a ZIP bomb - a small archive which fills up " \
      "the disk or the memory once unpacked.", entry
  end

  def compare_header_field(entry, field_name, central_value, local_value)
    return if central_value == local_value
    @report.add(:local_header_mismatch, entry) do
      "The #{field_name} of the entry #{name_of(entry)} is #{central_value} in the central directory, which is what we use, but #{local_value} in its local header"
    end
  end

  def check_overlap!(entry, entry_end, preceding, preceding_end, cdir_location)
    start = entry.local_file_header_offset
    if start >= cdir_location
      flag! :overlaps, "The local header of the entry #{name_of(entry)} is at offset #{start}, but the central directory starts at #{cdir_location} " \
        "and entries can only be in front of it. An archive which refers to the inside of its own central directory " \
        "uses the same bytes both as metadata and as file contents, which only happens when it has been crafted by hand.", entry
    end

    if preceding && preceding.local_file_header_offset == start
      flag! :overlaps, "The entries #{name_of(preceding)} and #{name_of(entry)} both use the local header at offset #{start}. " \
        "This is likely a ZIP bomb which repeats the same compressed data under many names, so that a small archive " \
        "unpacks to a huge amount of data.", entry
    end

    if preceding && start < preceding_end
      flag! :overlaps, "The entry #{name_of(entry)} starts at offset #{start}, inside of the entry #{name_of(preceding)} which ends at #{preceding_end}. " \
        "This is likely a ZIP bomb with overlapping entries, where the same compressed data gets unpacked many times over " \
        "(see https://www.bamsoftware.com/hacks/zipbomb/).", entry
    end

    if entry_end > cdir_location
      flag! :overlaps, "The entry #{name_of(entry)} ends at offset #{entry_end}, but the central directory starts at #{cdir_location}. " \
        "An entry which contains the central directory of its own archive uses the same bytes both as metadata and as file contents, " \
        "which only happens when it has been crafted by hand.", entry
    end
  end

  def encrypted?(entry)
    (entry.gp_flags & 0x0001) == 0x0001
  end

  def name_of(entry)
    inspect_name(entry.filename)
  end

  def inspect_name(filename)
    return filename.inspect if filename.bytesize <= MAX_INSPECTED_FILENAME_SIZE
    "#{filename.byteslice(0, MAX_INSPECTED_FILENAME_SIZE).inspect}... (#{filename.bytesize} bytes)"
  end

  def flag!(check, message, entry = nil)
    raise ZipKit::FileReader::SuspiciousArchive.new(message, check: check, entry: entry)
  end
end
