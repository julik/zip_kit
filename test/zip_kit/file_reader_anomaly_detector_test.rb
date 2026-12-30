require "test_helper"

class FileReaderAnomalyDetectorTest < TestCase
  Detector = ZipKit::FileReader.const_get(:AnomalyDetector) # is a private constant
  SanityCheck = ZipKit::FileReader::SanityCheck
  Anomaly = ZipKit::FileReader::Anomaly

  class Harmful < Anomaly
    harmful!

    def self.detect(entries:, **)
      entries.each { |entry| yield new("harmful", entry: entry) }
    end
  end

  class Harmless < Anomaly
    def self.detect(entries:, **)
      entries.each { |entry| yield new("harmless", entry: entry) }
    end
  end

  def detect(classes, sanity_check: SanityCheck.default, entries: [Object.new])
    detector = Detector.new(sanity_check)
    detector.detect(classes, entries: entries)
    detector.anomalies
  end

  test "raises for the first harmful anomaly" do
    entries = [Object.new, Object.new]
    error = assert_raises(ZipKit::FileReader::SuspiciousArchive) { detect([Harmless, Harmful], entries: entries) }
    assert_kind_of Harmful, error.anomaly
    assert_same entries.first, error.entry
    assert_equal :harmful, error.kind
  end

  test "records the anomalies which do not raise" do
    assert_equal [Harmless], detect([Harmless]).map(&:class)
    assert_equal [Harmless, Harmful], detect([Harmless, Harmful], sanity_check: SanityCheck.record_all).map(&:class)
  end

  test "does not look for the ones which are ignored" do
    never_looks_at = Class.new(Anomaly) do
      def self.detect(**)
        raise "should not have been called"
      end
    end
    assert_equal [], detect([never_looks_at, Harmful], sanity_check: SanityCheck.very_dangerously_ignore_all)
    assert_equal [Harmful], detect([never_looks_at, Harmful], sanity_check: SanityCheck.record_all.ignore(never_looks_at)).map(&:class)
  end

  test "records at most 100 of a kind, and an entry only once per kind" do
    entries = Array.new(150) { Object.new }
    anomalies = detect([Harmless, Harmful], sanity_check: SanityCheck.record_all, entries: entries)
    assert_equal({Harmless => 100, Harmful => 100}, anomalies.group_by(&:class).transform_values(&:length))

    assert_equal 2, detect([Harmless, Harmless], entries: entries.first(2)).length
  end

  test "still raises after recording 100 of the others" do
    entries = Array.new(150) { Object.new }
    assert_raises(ZipKit::FileReader::SuspiciousArchive) { detect([Harmless, Harmful], entries: entries) }
  end

  test "passes the settings on" do
    detector = Detector.new(SanityCheck.default.raise_on(:too_many_entries, limit: 5))
    detector.detect([Anomaly::TooManyEntries], num_entries: 5)
    error = assert_raises(ZipKit::FileReader::SuspiciousArchive) { detector.detect([Anomaly::TooManyEntries], num_entries: 6) }
    assert_includes error.message, "read it anyway with `validate: ZipKit::FileReader::SanityCheck.default.record(:too_many_entries)`"
  end

  test "looks for every anomaly there is" do
    stages = Detector.constants.map { |name| Detector.const_get(name) }.grep(Array).flatten.uniq
    defined = Anomaly.constants.map { |name| Anomaly.const_get(name) }.grep(Class)
    # The SymlinkResolver finds those
    assert_equal [Anomaly::UnsafeSymlink], defined - stages
  end
end
