# frozen_string_literal: true

# A central directory with more entries than the archive declares. Some programs only store the lower 16 bits of the entry
# count if there are more than 65535 entries.
class ZipKit::FileReader::Anomaly::ExcessCentralDirectoryEntries < ZipKit::FileReader::Anomaly
  SIGNATURE = [0x02014b50].pack("V").freeze
  private_constant :SIGNATURE

  # @param following_signature[String, nil] the 4 bytes which follow the last of the central directory entries
  def self.detect(num_entries:, following_signature:, **)
    return unless following_signature == SIGNATURE
    yield new("The central directory continues after the #{num_entries} entries the archive declares, and we do not read any further. " \
      "Some programs only store the lower 16 bits of the entry count if there are more than 65535 entries")
  end
end
