# frozen_string_literal: true

# An archive which says that it is empty, but has another end of central directory record which leads to files. An empty record only takes
# 22 bytes, and appending one is enough to make all of the files disappear. We do not return those files, so they can't harm us.
class ZipKit::FileReader::Anomaly::HiddenCentralDirectory < ZipKit::FileReader::Anomaly
  # @param hidden_eocd_offset[Integer, nil] the offset of the EOCD record which leads to files, if there is one
  def self.detect(hidden_eocd_offset:, **)
    return unless hidden_eocd_offset
    yield new("The archive says that it is empty, but the end of central directory record at offset #{hidden_eocd_offset} leads to a central directory " \
      "with files in it. An empty record has likely been added after it to hide those files.")
  end
end
