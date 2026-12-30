# frozen_string_literal: true

# Entries which can't all be unpacked: the same file twice, or a file where a directory needs to be.
#
# The same directory more than once is fine. Creating a directory is idempotent and there is no content to disagree
# about - and tools which merge archives (JARs, for instance) produce these a lot.
class ZipKit::FileReader::Anomaly::ConflictingPaths < ZipKit::FileReader::Anomaly
  harmful!

  Paths = ZipKit::FileReader::Anomaly::Paths
  private_constant :Paths

  class << self
    def detect(entries:, **)
      paths = entries.map { |entry| Paths.sortable(entry.filename) }
      Paths.each_conflict(entries, paths) do |first, second, second_is_inside, later|
        message = second_is_inside ? describe_file_as_directory(first, second) : describe_same_path(first, second)
        yield new(message, entry: later)
      end
    end

    private

    def describe_same_path(first, second)
      if Paths.named_as_directory?(first) || Paths.named_as_directory?(second)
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
