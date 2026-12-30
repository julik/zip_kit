# frozen_string_literal: true

# Entries which can't all be unpacked: the same file twice, or a file where a directory needs to be.
#
# The same directory more than once is fine. Creating a directory is idempotent and there is no content to disagree
# about - and tools which merge archives (JARs, for instance) produce these a lot.
class ZipKit::FileReader::Anomaly::ConflictingPaths < ZipKit::FileReader::Anomaly
  governed_by :duplicate_paths

  Paths = ZipKit::FileReader::Anomaly::Paths
  private_constant :Paths

  class << self
    def detect(entries:, **)
      paths = entries.map { |entry| Paths.sortable(entry.filename) }
      same_path_i = file_i = nil
      (0...entries.length).sort_by { |i| [paths[i], i] }.each do |i|
        if same_path_i && paths[i] == paths[same_path_i]
          first, second = entries.values_at(same_path_i, i)
          yield new(describe_same_path(first, second), entry: second) unless named_as_directory?(first) && named_as_directory?(second)
        else
          same_path_i = i
        end

        if file_i && Paths.inside?(paths[i], paths[file_i])
          yield new(describe_file_as_directory(entries[file_i], entries[i]), entry: entries[[file_i, i].max])
        elsif !named_as_directory?(entries[i])
          file_i = i
        end
      end
    end

    private

    def named_as_directory?(entry)
      entry.filename.b.end_with?("/", "\\")
    end

    def describe_same_path(first, second)
      if named_as_directory?(first) || named_as_directory?(second)
        "The entries #{quote(first.filename)} and #{quote(second.filename)} have the same path, but one is a file and " \
          "the other is a directory. What gets unpacked depends on the program, and one of them may replace the other after it has been checked."
      else
        "The path of the entry #{quote(second.filename)} is already used by the entry #{quote(first.filename)}. Some " \
          "programs use the first of such entries and others the last, so a harmless file can be shown to a scanner " \
          "while a malicious one gets unpacked over it."
      end
    end

    def describe_file_as_directory(file, nested)
      "The entry #{quote(file.filename)} is not a directory, but the entry #{quote(nested.filename)} has to be " \
        "placed inside of it. To unpack both a program has to replace one with the other."
    end
  end
end
