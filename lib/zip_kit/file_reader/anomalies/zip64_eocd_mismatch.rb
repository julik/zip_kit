# frozen_string_literal: true

# The Zip64 end of central directory record says something else than the standard one. We always use the Zip64 one.
class ZipKit::FileReader::Anomaly::Zip64EOCDMismatch < ZipKit::FileReader::Anomaly
  FIELDS = {
    "number of entries" => 0xFFFF,
    "central directory offset" => 0xFFFFFFFF,
    "central directory size" => 0xFFFFFFFF
  }.freeze
  private_constant :FIELDS

  # @param standard_eocd_values[Array<Integer>, nil] number of entries, offset and size from the standard EOCD record
  # @param zip64_eocd_values[Array<Integer>, nil] same, but from the Zip64 one
  def self.detect(standard_eocd_values:, zip64_eocd_values:, **)
    return unless zip64_eocd_values
    FIELDS.to_a.zip(standard_eocd_values, zip64_eocd_values) do |(name, overflow_value), standard, zip64|
      next if standard == overflow_value || standard == zip64
      yield new("The #{name} is #{standard} in the end of central directory record, but #{zip64} in its Zip64 counterpart, which is what we use")
    end
  end
end
