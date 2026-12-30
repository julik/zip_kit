# frozen_string_literal: true

# A central directory which is larger than what we are prepared to read into memory
class ZipKit::FileReader::Anomaly::OversizedCentralDirectory < ZipKit::FileReader::Anomaly
  governed_by :max_central_directory_size

  def self.detect(central_directory_size:, max_central_directory_size:, **)
    return unless max_central_directory_size && central_directory_size > max_central_directory_size
    yield new("The central directory takes up #{central_directory_size} bytes, and the limit is #{max_central_directory_size}. " \
      "All of it has to be read into memory, so an excessively large one can exhaust the memory of the reader.")
  end
end
