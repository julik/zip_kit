# frozen_string_literal: true

# Rubocop: convention: Missing top-level class documentation comment.
class ZipKit::FileReader::InflatingReader
  def initialize(from_io, entry, validation:, report:)
    @io = from_io
    @entry = entry
    @compressed_data_size = entry.compressed_size
    @uncompressed_data_size = entry.uncompressed_size
    @verify_sizes = validation.check?(:sizes)
    @verify_crc32 = validation.check?(:crc32)
    @crc32 = 0
    @report = report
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
      @crc32 = Zlib.crc32(chunk, @crc32) if @verify_crc32
      inflated << chunk
    end
    @zlib_inflater.inflate(compressed_chunk, &append)
    drain_inflater(&append) if @already_read == @compressed_data_size && !@zlib_inflater.finished?
    check_end_of_stream! if eof?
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

  def check_end_of_stream!
    if @verify_sizes && @already_inflated != @uncompressed_data_size
      message = "The entry inflates to #{@already_inflated} bytes, but its declared uncompressed size is #{@uncompressed_data_size}. " \
        "The size is likely spoofed to make the reader allocate memory or disk space for data which does not exist."
      raise ZipKit::FileReader::SuspiciousArchive.new(message, check: :sizes, entry: @entry)
    end

    @entry.verify_crc32!(@crc32) if @verify_crc32

    # zlib counts the input with an unsigned long, which only has 32 bits on Windows
    deflate_stream_size = @zlib_inflater.total_in
    if (deflate_stream_size & 0xFFFFFFFF) != (@compressed_data_size & 0xFFFFFFFF)
      @report.add(:excess_compressed_data, @entry) do
        "The deflated data of the entry ends after #{deflate_stream_size} bytes, but its declared compressed size is #{@compressed_data_size}. We do not unpack the remainder"
      end
    end
  end
end
