require "test_helper"

class FileReaderAnomalyDetectorTest < TestCase
  Detector = ZipKit::FileReader.const_get(:AnomalyDetector) # is a private constant
  Validation = ZipKit::FileReader::Validation
  Anomaly = ZipKit::FileReader::Anomaly

  class Harmful < Anomaly
    governed_by :paths

    def self.detect(entries:, **)
      entries.each { |entry| yield new("harmful", entry: entry) }
    end
  end

  class Harmless < Anomaly
    def self.detect(entries:, **)
      entries.each { |entry| yield new("harmless", entry: entry) }
    end
  end

  def detect(classes, validate: true, entries: [Object.new], **options)
    detector = Detector.new(Validation.from(validate), **options)
    detector.detect(classes, entries: entries)
    detector.anomalies
  end

  test "raises for the first anomaly with an enabled option" do
    entries = [Object.new, Object.new]
    error = assert_raises(ZipKit::FileReader::SuspiciousArchive) { detect([Harmless, Harmful], entries: entries) }
    assert_kind_of Harmful, error.anomaly
    assert_same entries.first, error.entry
    assert_equal :paths, error.check
    assert_equal "harmful If you trust this archive, disable the check with `validate: {paths: false}`", error.message
  end

  test "reports the anomalies which do not raise" do
    anomalies = detect([Harmless, Harmful], validate: {paths: false})
    assert_equal [Harmless, Harmful], anomalies.map(&:class)
  end

  test "reports at most 100 of a kind, and an entry only once per kind" do
    entries = Array.new(150) { Object.new }
    anomalies = detect([Harmless, Harmful], validate: false, entries: entries)
    assert_equal({Harmless => 100, Harmful => 100}, anomalies.group_by(&:class).transform_values(&:length))

    assert_equal 2, detect([Harmless, Harmless], entries: entries.first(2)).length
  end

  test "can be told to only report some of the anomalies" do
    assert_equal [Harmful], detect([Harmful], only_report: [Harmful]).map(&:class)
  end

  test "passes the limits on" do
    error = assert_raises(ZipKit::FileReader::SuspiciousArchive) do
      Detector.new(Validation.new(max_entries: 5)).detect([Anomaly::TooManyEntries], num_entries: 6)
    end
    assert_includes error.message, "`validate: {max_entries: nil}`"
  end

  test "looks for every anomaly there is, and every option does something" do
    stages = Detector.constants.map { |name| Detector.const_get(name) }.grep(Array).flatten.uniq
    defined = Anomaly.constants.map { |name| Anomaly.const_get(name) }.grep(Class)
    # The SymlinkResolver finds those
    assert_equal [Anomaly::UnsafeSymlink], defined - stages

    # The threshold is not a limit by itself, it belongs to max_compression_ratio
    options = Validation::CHECKS.keys + Validation::LIMITS.keys - [:compression_ratio_threshold]
    assert_equal options.sort, stages.map(&:option).compact.uniq.sort
  end
end
