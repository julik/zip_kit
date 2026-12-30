# frozen_string_literal: true

# Reading straight ahead has stopped somewhere else than at the central directory. The archive is truncated, or one of its
# entries is - {ZipKit::Streamer#rollback!} leaves those behind when writing a file fails. Without the central directory we
# can't tell where the next entry starts, so everything after that point is lost.
class ZipKit::FileReader::Anomaly::IncompleteRecovery < ZipKit::FileReader::Anomaly
  # What can follow the last entry: the central directory, or just the (Zip64) EOCD record if the archive is empty
  END_OF_ENTRIES = [0x02014b50, 0x06064b50, 0x06054b50].map { |signature| [signature].pack("V").freeze }.freeze
  private_constant :END_OF_ENTRIES

  # @param stopped_at[Integer] the offset where we have expected another entry
  # @param following_signature[String, nil] the 4 bytes at that offset
  def self.detect(entries:, stopped_at:, following_signature:, **)
    return if END_OF_ENTRIES.include?(following_signature)
    last_entry = entries.last
    culprit = "The entry #{quote(last_entry.filename)} which precedes it is likely incomplete, and there" if last_entry
    yield new("There is neither an entry nor a central directory at offset #{stopped_at}. #{culprit || "There"} " \
      "can be more entries which we could not recover", entry: last_entry)
  end
end
