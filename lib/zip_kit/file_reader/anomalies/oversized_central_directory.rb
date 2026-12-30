# frozen_string_literal: true

# A central directory which is larger than what we are prepared to read into memory
class ZipKit::FileReader::Anomaly::OversizedCentralDirectory < ZipKit::FileReader::Anomaly
  harmful!
  setting :limit, default: 128 * 1024 * 1024

  def self.detect(central_directory_size:, limit:, **)
    return unless limit && central_directory_size > limit
    yield new("The central directory takes up #{central_directory_size} bytes, and the limit is #{limit}. " \
      "All of it has to be read into memory, so an excessively large one can exhaust the memory of the reader.")
  end
end
