# frozen_string_literal: true

# An entry which is a directory according to its attributes and a file according to its filename, or the other way
# around. We go by the filename.
class ZipKit::FileReader::Anomaly::EntryTypeMismatch < ZipKit::FileReader::Anomaly
  def self.problem_with(entry)
    return unless entry.ambiguous_type?
    if entry.directory?
      "The entry #{quote(entry.filename)} is a file according to its attributes, but its filename has a trailing slash"
    else
      "The entry #{quote(entry.filename)} is a directory according to its attributes, but its filename has no trailing slash"
    end
  end
end
