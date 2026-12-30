# frozen_string_literal: true

# An entry which gets listed, but which we can't extract
class ZipKit::FileReader::Anomaly::UnsupportedEntry < ZipKit::FileReader::Anomaly
  def self.problem_with(entry)
    reason = entry.unsupported_feature
    "The entry #{quote(entry.filename)} can't be extracted: #{reason}" if reason
  end
end
