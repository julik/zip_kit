# frozen_string_literal: true

# Rubocop: convention: Missing top-level class documentation comment.
class ZipKit::FileReader::StoredReader
  def initialize(from_io, entry, detector)
    @io = from_io
    @entry = entry
    @compressed_data_size = entry.compressed_size
    @detector = detector
    @compute_crc32 = !detector.ignores?(ZipKit::FileReader::Anomaly::ChecksumMismatch)
    @crc32 = 0
    @already_read = 0
    detect_anomalies if eof?
  end

  def extract(n_bytes = nil)
    n_bytes ||= (@compressed_data_size - @already_read)

    return if eof?

    available = @compressed_data_size - @already_read

    return if available.zero?

    n_bytes = available if n_bytes > available

    return "" if n_bytes.zero?

    compressed_chunk = @io.read(n_bytes)

    # Must raise, since a caller looping until `eof?` would never stop otherwise
    if compressed_chunk.nil?
      raise ZipKit::FileReader::InvalidStructure, "The stored data of the entry ends prematurely, after #{@already_read} bytes"
    end

    @already_read += compressed_chunk.bytesize
    @crc32 = Zlib.crc32(compressed_chunk, @crc32) if @compute_crc32
    detect_anomalies if eof?
    compressed_chunk
  end

  def eof?
    @already_read >= @compressed_data_size
  end

  # @return [Array<ZipKit::FileReader::Anomaly>] what is odd about the data but did not raise. Complete once we are at `eof?`
  def anomalies
    @detector.anomalies
  end

  private

  def detect_anomalies
    @detector.detect(@detector.class::STORED_DATA, entry: @entry, actual_crc32: @crc32)
  end
end
