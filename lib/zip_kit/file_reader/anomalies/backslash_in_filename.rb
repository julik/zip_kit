# frozen_string_literal: true

# A filename with a backslash, which some programs on Windows write instead of a slash. If it leads outside of the
# directory the archive gets unpacked to it is a {PathTraversal}.
class ZipKit::FileReader::Anomaly::BackslashInFilename < ZipKit::FileReader::Anomaly
  harmful!

  def self.problem_with(entry)
    return unless entry.filename.b.include?("\\")

    "The filename #{quote(entry.filename)} contains a backslash. It is a directory separator on Windows but " \
      "a normal character elsewhere, so the same entry ends up in different places. The ZIP specification only permits forward slashes."
  end
end
