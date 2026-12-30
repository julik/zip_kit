# frozen_string_literal: true

# There is no local header where the central directory says it is, or it is damaged. Without it we do not know where the data of
# the entry starts, so if this does not raise the entry gets listed but can't be extracted.
class ZipKit::FileReader::Anomaly::UnreadableLocalHeader < ZipKit::FileReader::Anomaly
  harmful!

  # @param error[StandardError] what went wrong when reading the local header
  def self.detect(entry:, error:, **)
    yield new("The local header of the entry #{quote(entry.filename)} at offset #{entry.local_file_header_offset} can't be read (#{error.message}). " \
      "The archive is damaged, or the central directory leads to something else than an entry.", entry: entry)
  end
end
