# frozen_string_literal: true

# Several end of central directory records, each one leading to a central directory of its own. An archive can legitimately
# contain something which merely resembles such a record, for example when it has another archive stored
# inside - see {MultipleEOCDRecords}. But if several of them lead somewhere it can't be an accident.
class ZipKit::FileReader::Anomaly::CompetingCentralDirectories < ZipKit::FileReader::Anomaly
  governed_by :central_directory

  # @param usable_eocd_offsets[Array<Integer>] the offsets of the EOCD records which lead to a central directory
  def self.detect(usable_eocd_offsets:, **)
    return unless usable_eocd_offsets.length > 1
    yield new("The archive has several end of central directory records, at offsets #{usable_eocd_offsets.join(", ")}, " \
      "and every one of them leads to a central directory. This archive is deliberately made of several " \
      "archives, so that the files you get are not the files somebody else got when they inspected it.")
  end
end
