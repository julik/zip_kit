# frozen_string_literal: true

# Entries which overwrite each other on macOS and Windows, but not on Linux: their paths only differ in case, in how the characters
# are composed, or in characters the filesystem ignores. If they also conflict elsewhere it is a {ConflictingPaths}.
#
# Directories do not count. "Docs/a" and "docs/b" end up in the same directory, and nothing gets lost.
class ZipKit::FileReader::Anomaly::CasefoldConflict < ZipKit::FileReader::Anomaly
  harmful!

  Paths = ZipKit::FileReader::Anomaly::Paths
  private_constant :Paths

  class << self
    def detect(entries:, **)
      paths = entries.map { |entry| Paths.sortable(Paths.fold(entry.filename)) }
      Paths.each_conflict(entries, paths) do |first, second, second_is_inside, later|
        next if conflict_everywhere?(first, second, second_is_inside)
        yield new(describe(first, second, second_is_inside), entry: later)
      end
    end

    private

    def conflict_everywhere?(first, second, second_is_inside)
      first_path, second_path = Paths.sortable(first.filename), Paths.sortable(second.filename)
      second_is_inside ? Paths.inside?(second_path, first_path) : first_path == second_path
    end

    def describe(first, second, second_is_inside)
      if second_is_inside
        "The entry #{quote(first.filename)} is not a directory, but on macOS and Windows the entry #{quote(second.filename)} has to be " \
          "placed inside of it, since uppercase and lowercase are the same there. To unpack both a program has to replace one with the other."
      else
        "The filenames #{quote(first.filename)} and #{quote(second.filename)} are different on Linux but the same on macOS and Windows, where uppercase and " \
          "lowercase are the same, and so are the different ways to compose a character. One of the entries will overwrite the other there, so " \
          "a harmless file can be shown to a scanner while a malicious one gets unpacked over it."
      end
    end
  end
end
