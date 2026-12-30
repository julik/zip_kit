# frozen_string_literal: true

# More entries than we are prepared to read
class ZipKit::FileReader::Anomaly::TooManyEntries < ZipKit::FileReader::Anomaly
  governed_by :max_entries

  def self.detect(num_entries:, max_entries:, **)
    return unless max_entries && num_entries > max_entries
    yield new("The archive has at least #{num_entries} entries, and the limit is #{max_entries}. " \
      "An archive with lots of tiny entries can exhaust the memory of the reader, or the inodes of the disk it gets unpacked to.")
  end
end
