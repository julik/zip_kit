# frozen_string_literal: true

# An entry which inflates to less data than it declares. We stop inflating once there is more than it declares.
class ZipKit::FileReader::Anomaly::UncompressedSizeMismatch < ZipKit::FileReader::Anomaly
  governed_by :sizes

  # @param actual_uncompressed_size[Integer] how many bytes we have extracted
  def self.detect(entry:, actual_uncompressed_size:, **)
    return if actual_uncompressed_size == entry.uncompressed_size
    yield new("The entry inflates to #{actual_uncompressed_size} bytes, but its declared uncompressed size is #{entry.uncompressed_size}. " \
      "The size is likely spoofed to make the reader allocate memory or disk space for data which does not exist.", entry: entry)
  end
end
