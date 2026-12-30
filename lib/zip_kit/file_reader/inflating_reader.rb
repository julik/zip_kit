# frozen_string_literal: true

# Rubocop: convention: Missing top-level class documentation comment.
class ZipKit::FileReader::InflatingReader
  def initialize(from_io, entry, detector)
    @io = from_io
    @entry = entry
    @compressed_data_size = entry.compressed_size
    @uncompressed_data_size = entry.uncompressed_size
    @detector = detector
    @compute_crc32 = detector.wants?(ZipKit::FileReader::Anomaly::ChecksumMismatch)
    @crc32 = 0
    @already_read = 0
    @already_inflated = 0
    @zlib_inflater = ::Zlib::Inflate.new(-Zlib::MAX_WBITS)
  end

  def extract(n_bytes = nil)
    n_bytes ||= (@compressed_data_size - @already_read)

    return if eof?

    available = @compressed_data_size - @already_read

    # Must raise, since a caller looping until `eof?` would never stop otherwise
    raise_truncated if available.zero?

    n_bytes = available if n_bytes > available

    return "" if n_bytes.zero?

    compressed_chunk = @io.read(n_bytes)

    raise_truncated if compressed_chunk.nil?

    @already_read += compressed_chunk.bytesize

    # Inflate in chunks, so that we can stop before inflating much past the declared size
    inflated = "".b
    append = ->(chunk) do
      @already_inflated += chunk.bytesize
      if @already_inflated > @uncompressed_data_size
        raise ZipKit::FileReader::InvalidStructure, "The entry inflates to more than its declared uncompressed size of #{@uncompressed_data_size} bytes"
      end
      @crc32 = Zlib.crc32(chunk, @crc32) if @compute_crc32
      inflated << chunk
    end
    @zlib_inflater.inflate(compressed_chunk, &append)
    drain_inflater(&append) if @already_read == @compressed_data_size && !@zlib_inflater.finished?
    if eof?
      @detector.detect(@detector.class::DEFLATED_DATA, entry: @entry, actual_crc32: @crc32,
        actual_uncompressed_size: @already_inflated, actual_compressed_size: @zlib_inflater.total_in)
    end
    inflated
  rescue Zlib::Error => e
    raise ZipKit::FileReader::InvalidStructure, "The deflated data of the entry is damaged (#{e.message})"
  end

  def eof?
    # Some writers mark empty entries as deflated, but do not output an empty deflate stream for them
    @zlib_inflater.finished? || (@compressed_data_size.zero? && @uncompressed_data_size.zero?)
  end

  private

  # When given a block, `inflate` can return once it is out of input while zlib still has output pending - up to
  # the entire contents of a small entry. More input would push it out, but at the end of the data there is none
  def drain_inflater(&blk)
    @zlib_inflater.finish(&blk)
  rescue Zlib::BufError
    # The deflate stream is truncated. We raise on the next call, so that the caller still gets what we did inflate
  end

  def raise_truncated
    raise ZipKit::FileReader::InvalidStructure, "The deflated data of the entry ends prematurely, after #{@already_read} bytes"
  end
end
