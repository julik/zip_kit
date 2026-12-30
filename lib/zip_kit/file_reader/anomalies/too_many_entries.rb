# frozen_string_literal: true

# More entries than we are prepared to read
class ZipKit::FileReader::Anomaly::TooManyEntries < ZipKit::FileReader::Anomaly
  harmful!
  setting :limit, default: 500_000

  def self.detect(num_entries:, limit:, **)
    return unless limit && num_entries > limit
    yield new("The archive has at least #{num_entries} entries, and the limit is #{limit}. " \
      "An archive with lots of tiny entries can exhaust the memory of the reader, or the inodes of the disk it gets unpacked to.")
  end
end
