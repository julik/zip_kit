# frozen_string_literal: true

# Data after the end of the deflate stream of an entry, which we do not unpack
class ZipKit::FileReader::Anomaly::ExcessCompressedData < ZipKit::FileReader::Anomaly
  # @param actual_compressed_size[Integer] where the deflate stream has ended
  def self.detect(entry:, actual_compressed_size:, **)
    # zlib counts the input with an unsigned long, which only has 32 bits on Windows
    return if (actual_compressed_size & 0xFFFFFFFF) == (entry.compressed_size & 0xFFFFFFFF)
    yield new("The deflated data of the entry ends after #{actual_compressed_size} bytes, but its declared compressed size is " \
      "#{entry.compressed_size}. We do not unpack the remainder", entry: entry)
  end
end
