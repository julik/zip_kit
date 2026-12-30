# frozen_string_literal: true

# Rubocop: convention: Missing top-level class documentation comment.
class ZipKit::FileReader::InflatingReader
  def initialize(from_io, compressed_data_size, uncompressed_data_size)
    @io = from_io
    @compressed_data_size = compressed_data_size
    @uncompressed_data_size = uncompressed_data_size
    @already_read = 0
    @already_inflated = 0
    @zlib_inflater = ::Zlib::Inflate.new(-Zlib::MAX_WBITS)
  end

  def extract(n_bytes = nil)
    n_bytes ||= (@compressed_data_size - @already_read)

    return if eof?

    available = @compressed_data_size - @already_read

    return if available.zero?

    n_bytes = available if n_bytes > available

    return "" if n_bytes.zero?

    compressed_chunk = @io.read(n_bytes)

    return if compressed_chunk.nil?

    @already_read += compressed_chunk.bytesize

    # Inflate in chunks, so that we can stop before inflating much past the declared size
    inflated = "".b
    append = ->(chunk) do
      @already_inflated += chunk.bytesize
      if @already_inflated > @uncompressed_data_size
        raise ZipKit::FileReader::InvalidStructure, "The entry inflates to more than its declared uncompressed size of #{@uncompressed_data_size} bytes"
      end
      inflated << chunk
    end
    @zlib_inflater.inflate(compressed_chunk, &append)
    drain_inflater(&append) if @already_read == @compressed_data_size && !eof?
    inflated
  end

  def eof?
    @zlib_inflater.finished?
  end

  private

  # When given a block, `inflate` can return once it is out of input while zlib still has output pending - up to
  # the entire contents of a small entry. More input would push it out, but at the end of the data there is none
  def drain_inflater(&blk)
    @zlib_inflater.finish(&blk)
  rescue Zlib::BufError
    # The deflate stream is truncated. The next call to `extract` returns nil while `eof?` stays false
  end
end
