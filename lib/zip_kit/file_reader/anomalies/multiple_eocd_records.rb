# frozen_string_literal: true

# Several places which look like an end of central directory record
class ZipKit::FileReader::Anomaly::MultipleEOCDRecords < ZipKit::FileReader::Anomaly
  # @param eocd_offsets[Array<Integer>] the offsets of everything which looks like an EOCD record
  def self.detect(eocd_offsets:, **)
    return unless eocd_offsets.length > 1
    yield new("There are #{eocd_offsets.length} possible end of central directory records, at offsets #{eocd_offsets.first(8).join(", ")}")
  end
end
