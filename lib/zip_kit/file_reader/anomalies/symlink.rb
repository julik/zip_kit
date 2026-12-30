# frozen_string_literal: true

# An entry which is a symlink. macOS applications have them, but if you do not expect any it is easier to refuse all of them
# than to find out where each one leads.
class ZipKit::FileReader::Anomaly::Symlink < ZipKit::FileReader::Anomaly
  def self.problem_with(entry)
    return unless entry.symlink?
    "The entry #{quote(entry.filename)} is a symbolic link. It can point to anything, including files outside of the archive - so " \
      "code which creates it and then follows it can be made to read or overwrite those."
  end
end
