# frozen_string_literal: true

# Looks for anomalies, and decides what to do with the ones it finds: raise, report, or nothing
class ZipKit::FileReader::AnomalyDetector
  Anomaly = ZipKit::FileReader::Anomaly
  private_constant :Anomaly

  # What to look for at every stage of reading, in order. An archive usually has more than one thing wrong with it, and
  # the first one we find is the one which raises - so the ones with the best explanation go first.
  END_OF_ARCHIVE = [
    Anomaly::CompetingCentralDirectories,
    Anomaly::TooManyEOCDRecords,
    Anomaly::MultipleEOCDRecords
  ].freeze

  # Before reading the central directory into memory
  CENTRAL_DIRECTORY_LOCATION = [
    Anomaly::Zip64EOCDMismatch,
    Anomaly::TooManyEntries,
    Anomaly::SpoofedEntryCount,
    Anomaly::OversizedCentralDirectory
  ].freeze

  CENTRAL_DIRECTORY = [
    Anomaly::PlantedCentralDirectory,
    Anomaly::ExcessCentralDirectoryEntries
  ].freeze

  # Before reading the local headers, since that takes at least one read per entry
  ENTRIES = [
    Anomaly::SpoofedSize,
    Anomaly::OverlappingEntries,
    Anomaly::CompressionBomb,
    Anomaly::ExcessiveUncompressedSize,
    Anomaly::PathTraversal,
    Anomaly::UnsafeFilename,
    Anomaly::UnknownFilenameEncoding,
    Anomaly::WriteThroughSymlink,
    Anomaly::ConflictingPaths,
    Anomaly::EntryTypeMismatch,
    Anomaly::DirectoryWithContents,
    Anomaly::UnicodePathMismatch,
    Anomaly::InvisibleCharacters,
    Anomaly::UnportableFilename,
    Anomaly::SimilarFilenames
  ].freeze

  # When reading straight ahead. We have found these entries by going from one to the next, so they can't overlap
  RECOVERED_ENTRIES = [
    Anomaly::IncompleteRecovery,
    *(ENTRIES - [Anomaly::OverlappingEntries])
  ].freeze

  LOCAL_HEADER = [
    Anomaly::LocalHeaderMismatch,
    Anomaly::OverlappingEntries
  ].freeze

  STORED_DATA = [
    Anomaly::ChecksumMismatch
  ].freeze

  DEFLATED_DATA = [
    Anomaly::UncompressedSizeMismatch,
    Anomaly::ChecksumMismatch,
    Anomaly::ExcessCompressedData
  ].freeze

  # An archive can have hundreds of thousands of entries with something odd about each one
  MAX_REPORTED_PER_KIND = 100

  private_constant :MAX_REPORTED_PER_KIND

  # @param validation[ZipKit::FileReader::Validation] tells which anomalies raise
  # @param destination[#<<, nil] where to send the ones which do not
  # @param only_report[Array<Class>] the ones which do not raise regardless of the validation
  def initialize(validation, destination = nil, only_report: [])
    @only_report = only_report
    @validation = validation
    @destination = destination
    @reported = Hash.new { |h, anomaly_class| h[anomaly_class] = [] }
  end

  # @param anomaly_classes[Array<Class>] what to look for
  # @param facts[Hash] everything known about the archive at this point, see {ZipKit::FileReader::Anomaly.detect}
  # @raise [ZipKit::FileReader::SuspiciousArchive]
  # @return [void]
  def detect(anomaly_classes, **facts)
    anomaly_classes.each do |anomaly_class|
      next unless wants?(anomaly_class)
      anomaly_class.detect(**facts, **@validation.limits) do |anomaly|
        raise ZipKit::FileReader::SuspiciousArchive.new(anomaly) if raises?(anomaly_class)
        report(anomaly)
        break unless wants?(anomaly_class)
      end
    end
  end

  # Tells whether it makes sense to look for the anomaly
  #
  # @param anomaly_class[Class]
  # @return [Boolean]
  def wants?(anomaly_class)
    raises?(anomaly_class) || (!@destination.nil? && @reported[anomaly_class].length < MAX_REPORTED_PER_KIND)
  end

  private

  def raises?(anomaly_class)
    !anomaly_class.option.nil? && !@only_report.include?(anomaly_class) && @validation.enabled?(anomaly_class.option)
  end

  def report(anomaly)
    # We look for overlaps twice, and the second time we are going to find the same ones
    return if anomaly.entry && @reported[anomaly.class].any? { |reported| reported.entry.equal?(anomaly.entry) }
    @reported[anomaly.class] << anomaly
    @destination << anomaly
  end
end
