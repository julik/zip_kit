# frozen_string_literal: true

# An entry which gets written to wherever a symlink points, instead of where its filename says. That is the case for "link/f" if
# "link" is a symlink, and for another entry called "link". On macOS and Windows "LINK/f" does the same.
class ZipKit::FileReader::Anomaly::WriteThroughSymlink < ZipKit::FileReader::Anomaly
  governed_by :path_traversal

  Paths = ZipKit::FileReader::Anomaly::Paths
  private_constant :Paths

  def self.detect(entries:, **)
    return if entries.none?(&:symlink?)

    paths = entries.map { |entry| Paths.sortable(Paths.fold(entry.filename)) }
    link_i = nil
    (0...entries.length).sort_by { |i| [paths[i], entries[i].symlink? ? 0 : 1] }.each do |i|
      if link_i && (paths[i] == paths[link_i] || Paths.inside?(paths[i], paths[link_i]))
        yield new("The entry #{quote(entries[i].filename)} would get written _through_ the symbolic link #{quote(entries[link_i].filename)}. " \
          "If the link points to \"/etc\", for example, this overwrites a file in \"/etc\" even though neither filename looks dangerous.", entry: entries[i])
      elsif entries[i].symlink?
        link_i = i
      end
    end
  end
end
