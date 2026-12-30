# frozen_string_literal: true

# Entries which share bytes with one another, or with the central directory
class ZipKit::FileReader::Anomaly::OverlappingEntries < ZipKit::FileReader::Anomaly
  governed_by :overlaps

  # The fixed-size fields of a local header. The filename and the extra field add to that, but their
  # sizes in the local header can differ from the ones in the central directory
  MIN_LOCAL_HEADER_SIZE = 30
  private_constant :MIN_LOCAL_HEADER_SIZE

  # Until the local header of an entry has been read we do not know where the data starts, but we do know the
  # least amount of space it takes. That already gives away most of the overlaps.
  #
  # @param central_directory_location[Integer, nil] the offset of the central directory, if it is known
  def self.detect(entries:, central_directory_location: nil, **)
    furthest = nil # An entry can overlap with several of the ones which follow it
    entries.sort_by(&:local_file_header_offset).each do |entry|
      message = overlap_with_central_directory(entry, central_directory_location) if central_directory_location
      message ||= overlap_with_entry(entry, furthest) if furthest
      yield new(message, entry: entry) if message
      furthest = entry if furthest.nil? || end_of(entry) > end_of(furthest)
    end
  end

  class << self
    # @param entry[ZipKit::FileReader::ZipEntry]
    # @return [Integer] the offset right after the data of the entry, as far as we can tell
    def end_of(entry)
      data_offset = entry.known_offset? ? entry.compressed_data_offset : entry.local_file_header_offset + MIN_LOCAL_HEADER_SIZE
      data_offset + entry.compressed_size
    end

    private

    def overlap_with_central_directory(entry, central_directory_location)
      start = entry.local_file_header_offset
      if start >= central_directory_location
        "The local header of the entry #{quote(entry.filename)} is at offset #{start}, but the central directory starts at #{central_directory_location} " \
          "and entries can only be in front of it. An archive which refers to the inside of its own central directory " \
          "uses the same bytes both as metadata and as file contents, which only happens when it has been crafted by hand."
      elsif end_of(entry) > central_directory_location
        "The entry #{quote(entry.filename)} ends at offset #{end_of(entry)}, but the central directory starts at #{central_directory_location}. " \
          "An entry which contains the central directory of its own archive uses the same bytes both as metadata and as file contents, " \
          "which only happens when it has been crafted by hand."
      end
    end

    def overlap_with_entry(entry, preceding)
      start = entry.local_file_header_offset
      if preceding.local_file_header_offset == start
        "The entries #{quote(preceding.filename)} and #{quote(entry.filename)} both use the local header at offset #{start}. " \
          "This is likely a ZIP bomb which repeats the same compressed data under many names, so that a small archive " \
          "unpacks to a huge amount of data."
      elsif start < end_of(preceding)
        "The entry #{quote(entry.filename)} starts at offset #{start}, inside of the entry #{quote(preceding.filename)} which ends at #{end_of(preceding)}. " \
          "This is likely a ZIP bomb with overlapping entries, where the same compressed data gets unpacked many times over " \
          "(see https://www.bamsoftware.com/hacks/zipbomb/)."
      end
    end
  end
end
