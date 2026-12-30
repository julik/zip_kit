# frozen_string_literal: true

# More entries than there is space for in the central directory
class ZipKit::FileReader::Anomaly::SpoofedEntryCount < ZipKit::FileReader::Anomaly
  governed_by :central_directory

  # The fixed-size fields of a central directory entry
  MIN_ENTRY_SIZE = 46
  private_constant :MIN_ENTRY_SIZE

  # @param central_directory_space[Integer] how many bytes there are between the start of the central directory and the EOCD
  def self.detect(num_entries:, central_directory_space:, **)
    return unless num_entries * MIN_ENTRY_SIZE > central_directory_space
    yield new("The archive declares #{num_entries} entries, but the #{central_directory_space} bytes of its central directory " \
      "cannot hold that many. The entry count is likely spoofed to make readers allocate memory for entries which do not exist.")
  end
end
