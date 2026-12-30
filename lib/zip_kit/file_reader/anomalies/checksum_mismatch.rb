# frozen_string_literal: true

# An entry with contents which do not match the CRC32 in the archive
class ZipKit::FileReader::Anomaly::ChecksumMismatch < ZipKit::FileReader::Anomaly
  governed_by :crc32

  # @param actual_crc32[Integer] the CRC32 of what we have extracted
  def self.detect(entry:, actual_crc32:, **)
    return if actual_crc32 == entry.crc32
    yield new("The CRC32 of the extracted data is 0x%08X, but the archive says it should be 0x%08X. " \
      "The data is either damaged, or has been tampered with." % [actual_crc32, entry.crc32], entry: entry)
  end
end
