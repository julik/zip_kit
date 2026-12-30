# frozen_string_literal: true

# A directory which has data. Programs create the directory and ignore the data, so nobody gets to see it.
class ZipKit::FileReader::Anomaly::DirectoryWithContents < ZipKit::FileReader::Anomaly
  def self.problem_with(entry)
    return unless entry.directory? && entry.uncompressed_size.to_i > 0
    "The entry #{quote(entry.filename)} is a directory, but it has #{entry.uncompressed_size} bytes of data. " \
      "Unpacking the archive does not show that they are there"
  end
end
