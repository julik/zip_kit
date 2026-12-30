# frozen_string_literal: true

# More uncompressed data than we are prepared to unpack
class ZipKit::FileReader::Anomaly::ExcessiveUncompressedSize < ZipKit::FileReader::Anomaly
  governed_by :max_total_uncompressed_size

  def self.detect(entries:, max_total_uncompressed_size:, **)
    return unless max_total_uncompressed_size
    uncompressed_size = entries.sum(&:uncompressed_size)
    return unless uncompressed_size > max_total_uncompressed_size
    yield new("The archive declares #{uncompressed_size} bytes of uncompressed data, and the limit is #{max_total_uncompressed_size}. " \
      "Unpacking it could fill up the disk or the memory.")
  end
end
