# frozen_string_literal: true

# Rubocop: convention: Missing top-level class documentation comment.
class ZipKit::FileReader::StoredReader
  def initialize(from_io, entry, validation:)
    @io = from_io
    @entry = entry
    @compressed_data_size = entry.compressed_size
    @verify_crc32 = validation.check?(:crc32)
    @crc32 = 0
    @already_read = 0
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
    if @verify_crc32
      @crc32 = Zlib.crc32(compressed_chunk, @crc32)
      @entry.verify_crc32!(@crc32) if eof?
    end
    compressed_chunk
  end

  def eof?
    @already_read >= @compressed_data_size
  end
end
