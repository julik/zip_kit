# frozen_string_literal: true

# An entry which declares sizes that are not possible
class ZipKit::FileReader::Anomaly::SpoofedSize < ZipKit::FileReader::Anomaly
  governed_by :sizes

  # Deflate can output at most 258 bytes per 2 bits of input (a match of maximum length, where both the length
  # and the distance have a 1-bit code), see https://zlib.net/zlib_tech.html
  MAX_DEFLATE_RATIO = 1032
  private_constant :MAX_DEFLATE_RATIO

  def self.problem_with(entry)
    # Encryption adds a header to the data, so a stored entry gets larger
    if entry.storage_mode == 0 && !entry.encrypted? && entry.compressed_size != entry.uncompressed_size
      "The entry #{quote(entry.filename)} is stored without compression, but declares #{entry.compressed_size} bytes of compressed data " \
        "and #{entry.uncompressed_size} bytes of uncompressed data. The two must be equal. A spoofed size is used to get past size limits, " \
        "or to make the reader allocate memory for data which does not exist."
    elsif entry.storage_mode == 8 && entry.uncompressed_size > entry.compressed_size * MAX_DEFLATE_RATIO
      "The entry #{quote(entry.filename)} declares #{entry.uncompressed_size} bytes of uncompressed data, but its #{entry.compressed_size} bytes " \
        "of deflated data can inflate to at most #{entry.compressed_size * MAX_DEFLATE_RATIO}. The size is likely spoofed to make " \
        "the reader allocate memory or disk space for data which does not exist."
    end
  end
end
