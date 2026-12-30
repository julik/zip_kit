# frozen_string_literal: true

# An entry with a different filename in its Info-ZIP Unicode path extra field, which we do not use
class ZipKit::FileReader::Anomaly::UnicodePathMismatch < ZipKit::FileReader::Anomaly
  def self.problem_with(entry)
    # If the standard filename is in a legacy encoding the two are expected to differ
    return if entry.unicode_path.nil? || !entry.filename.ascii_only? || entry.unicode_path == entry.filename.b
    "The entry #{quote(entry.filename)} is called #{quote(entry.unicode_path)} in its Unicode path extra field, which we do not use"
  end
end
