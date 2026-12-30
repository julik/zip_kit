# frozen_string_literal: true

# An entry, or an entire archive, which expands to way more data than one would expect given its size
class ZipKit::FileReader::Anomaly::CompressionBomb < ZipKit::FileReader::Anomaly
  governed_by :max_compression_ratio

  # @param max_compression_ratio[Numeric, nil] how many times larger the uncompressed data may be
  # @param compression_ratio_threshold[Integer, nil] do not look at the ratio if there are fewer uncompressed bytes than this
  def self.detect(entries:, max_compression_ratio:, compression_ratio_threshold:, **)
    return unless max_compression_ratio

    expands_too_much = ->(compressed_size, uncompressed_size) {
      uncompressed_size > compression_ratio_threshold.to_i && uncompressed_size > compressed_size * max_compression_ratio
    }
    describe = ->(subject, compressed_size, uncompressed_size) {
      "#{subject} expands from #{compressed_size} to #{uncompressed_size} bytes, which is more than #{max_compression_ratio} times its " \
        "compressed size. This is likely a ZIP bomb - a small archive which fills up the disk or the memory once unpacked."
    }

    entries.each do |e|
      next unless expands_too_much.call(e.compressed_size, e.uncompressed_size)
      yield new(describe.call("The entry #{quote(e.filename)}", e.compressed_size, e.uncompressed_size), entry: e)
    end

    compressed_size = entries.sum(&:compressed_size)
    uncompressed_size = entries.sum(&:uncompressed_size)
    yield new(describe.call("The archive", compressed_size, uncompressed_size)) if expands_too_much.call(compressed_size, uncompressed_size)
  end
end
