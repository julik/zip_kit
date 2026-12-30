# frozen_string_literal: true

# More uncompressed data than we are prepared to unpack
class ZipKit::FileReader::Anomaly::ExcessiveUncompressedSize < ZipKit::FileReader::Anomaly
  harmful!
  setting :limit, default: nil

  def self.detect(entries:, limit:, **)
    return unless limit
    uncompressed_size = entries.sum(&:uncompressed_size)
    return unless uncompressed_size > limit
    yield new("The archive declares #{uncompressed_size} bytes of uncompressed data, and the limit is #{limit}. " \
      "Unpacking it could fill up the disk or the memory.")
  end
end
