# frozen_string_literal: true

# A symlink which does not lead to a file or directory in the same archive. Gets found by {ZipKit::FileReader::SymlinkResolver}, since that
# requires reading from the archive.
class ZipKit::FileReader::Anomaly::UnsafeSymlink < ZipKit::FileReader::Anomaly
  def self.for(entry, problem)
    new("The symlink #{quote(entry.filename)} #{problem}. Symlinks which do not lead to a file or directory " \
      "in the same archive are used to overwrite files outside of the directory the archive gets unpacked to, or to get " \
      "access to private files on the machine which unpacks it.", entry: entry)
  end
end
