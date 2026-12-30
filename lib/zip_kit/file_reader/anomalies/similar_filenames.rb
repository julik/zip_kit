# frozen_string_literal: true

# Filenames which are the same on macOS and Windows, but not elsewhere. Honest archives do contain those.
class ZipKit::FileReader::Anomaly::SimilarFilenames < ZipKit::FileReader::Anomaly
  Paths = ZipKit::FileReader::Anomaly::Paths
  private_constant :Paths

  def self.detect(entries:, **)
    seen = {}
    entries.each do |entry|
      similar = (seen[Paths.fold(entry.filename)] ||= entry)
      next if similar.filename.b == entry.filename.b
      yield new("The filenames #{quote(similar.filename)} and #{quote(entry.filename)} only differ in case or in how their characters are composed, " \
        "so on macOS and Windows one of them will overwrite the other", entry: entry)
    end
  end
end
