# frozen_string_literal: true

# A second central directory, complete with entries which are in the archive. The central directory of an archive
# which is stored inside of this one does not count, since its entries do not lead anywhere.
class ZipKit::FileReader::Anomaly::PlantedCentralDirectory < ZipKit::FileReader::Anomaly
  governed_by :central_directory

  # @param central_directory_location[Integer] where the archive says it is, and what we have read
  # @param second_central_directory_location[Integer, nil] where the other one is
  def self.detect(central_directory_location:, second_central_directory_location:, **)
    return unless second_central_directory_location
    yield new("The archive has two central directories, both with entries which lead to files in the archive. The one at offset #{central_directory_location} " \
      "is where the archive says it should be, but the one at #{second_central_directory_location} is where it should be going by its size. The first one is likely planted, " \
      "for example inside of the contents of a file, so that you get other files than the ones the archive appears to contain.")
  end
end
