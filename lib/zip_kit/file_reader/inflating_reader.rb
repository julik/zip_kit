# frozen_string_literal: true

# Rubocop: convention: Missing top-level class documentation comment.
class ZipKit::FileReader::InflatingReader
  Anomaly = ZipKit::FileReader::Anomaly

  # How much a single `extract` may return, unless the caller asks to read more than that
  MAX_INFLATED_BYTES = 16 * 1024 * 1024
  # The limit only gets checked in between these, and each can inflate to about 4 MB
  COMPRESSED_SLICE_SIZE = 4 * 1024
  private_constant :Anomaly, :MAX_INFLATED_BYTES, :COMPRESSED_SLICE_SIZE

  def initialize(from_io, entry, detector)
    @io = from_io
    @entry = entry
    @compressed_data_size = entry.compressed_size
    @uncompressed_data_size = entry.uncompressed_size
    @detector = detector
    @compute_crc32 = !detector.ignores?(Anomaly::ChecksumMismatch)
    @stop_at_declared_size = detector.raises_on?(Anomaly::UncompressedSizeMismatch)
    @crc32 = 0
    @already_read = 0
    @already_inflated = 0
    @pending = "".b # Compressed data which we have read but not inflated yet
    @pending_at = 0
    @zlib_inflater = ::Zlib::Inflate.new(-Zlib::MAX_WBITS)
    detect_anomalies if eof?
  end

  def extract(n_bytes = nil)
    return if eof?

    # Must raise, since a caller looping until `eof?` would never stop otherwise
    raise_truncated if unread.zero? && pending.zero?

    return "" if n_bytes == 0

    max_inflated_bytes = [n_bytes, MAX_INFLATED_BYTES].max if n_bytes
    read_compressed([n_bytes || unread, unread].min) if pending.zero? || n_bytes.nil?

    # Inflate in chunks, so that we can stop before inflating much past the declared size
    inflated = "".b
    append = ->(chunk) do
      @already_inflated += chunk.bytesize
      if @stop_at_declared_size && @already_inflated > @uncompressed_data_size
        raise ZipKit::FileReader::SuspiciousArchive.new(Anomaly::UncompressedSizeMismatch.new("The entry inflates to more than its declared uncompressed size of #{@uncompressed_data_size} bytes. " \
          "The size is likely spoofed to get past size limits.", entry: @entry))
      end
      @crc32 = Zlib.crc32(chunk, @crc32) if @compute_crc32
      inflated << chunk
    end
    until pending.zero? || @zlib_inflater.finished? || (max_inflated_bytes && inflated.bytesize >= max_inflated_bytes)
      slice = @pending.byteslice(@pending_at, COMPRESSED_SLICE_SIZE)
      @pending_at += slice.bytesize
      @zlib_inflater.inflate(slice, &append)
    end
    drain_inflater(&append) if unread.zero? && pending.zero? && !@zlib_inflater.finished?
    detect_anomalies if eof?
    inflated
  rescue Zlib::Error => e
    raise ZipKit::FileReader::InvalidStructure, "The deflated data of the entry is damaged (#{e.message})"
  end

  def eof?
    # Some writers mark empty entries as deflated, but do not output an empty deflate stream for them
    @zlib_inflater.finished? || (@compressed_data_size.zero? && @uncompressed_data_size.zero?)
  end

  # @return [Array<ZipKit::FileReader::Anomaly>] what is odd about the data but did not raise. Complete once we are at `eof?`
  def anomalies
    @detector.anomalies
  end

  private

  def unread
    @compressed_data_size - @already_read
  end

  def pending
    @pending.bytesize - @pending_at
  end

  def read_compressed(n_bytes)
    return if n_bytes.zero?
    compressed_chunk = @io.read(n_bytes)
    raise_truncated if compressed_chunk.nil?

    @already_read += compressed_chunk.bytesize
    @pending = @pending.byteslice(@pending_at, pending) << compressed_chunk
    @pending_at = 0
  end

  def detect_anomalies
    @detector.detect(@detector.class::DEFLATED_DATA, entry: @entry, actual_crc32: @crc32,
      actual_uncompressed_size: @already_inflated, actual_compressed_size: @zlib_inflater.total_in)
  end

  # When given a block, `inflate` can return once it is out of input while zlib still has output pending - up to
  # the entire contents of a small entry. More input would push it out, but at the end of the data there is none
  def drain_inflater(&blk)
    @zlib_inflater.finish(&blk)
  rescue Zlib::BufError
    # The deflate stream is truncated. We raise on the next call, so that the caller still gets what we did inflate -
    # the last of which is in the buffer, and does not get passed to the block
    blk.call(@zlib_inflater.flush_next_out)
  end

  def raise_truncated
    raise ZipKit::FileReader::InvalidStructure, "The deflated data of the entry ends prematurely, after #{@already_read} bytes"
  end
end
