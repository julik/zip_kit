# frozen_string_literal: true

# More end of central directory records than we are prepared to examine. Normally the comment of each one has to reach exactly to
# the end of the archive, so this does not happen by accident. If none of them does we count every signature after the start of
# the central directory.
class ZipKit::FileReader::Anomaly::TooManyEOCDRecords < ZipKit::FileReader::Anomaly
  harmful!

  # @param eocd_offsets[Array<Integer>] the offsets of everything which looks like an EOCD record
  # @param max_eocd_candidates[Integer] how many of them we examine
  def self.detect(eocd_offsets:, max_eocd_candidates:, **)
    return unless eocd_offsets.length > max_eocd_candidates
    yield new("The archive has #{eocd_offsets.length} end of central directory records, and we examine at most #{max_eocd_candidates}. " \
      "The excess ones are likely decoys, which hide that the archive has several central directories.")
  end
end
