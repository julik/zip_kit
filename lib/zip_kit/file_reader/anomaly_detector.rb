# frozen_string_literal: true

# Looks for anomalies, and decides what to do with the ones it finds: raise, record it, or nothing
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

  # If there is no EOCD record which finishes exactly at the end of the archive
  DAMAGED_END_OF_ARCHIVE = [
    *END_OF_ARCHIVE,
    Anomaly::EOCDCommentSizeMismatch
  ].freeze

  # If the EOCD record says there are no entries
  EMPTY_ARCHIVE = [
    Anomaly::HiddenCentralDirectory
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
    Anomaly::BackslashInFilename,
    Anomaly::RedundantPathComponent,
    Anomaly::UnknownFilenameEncoding,
    Anomaly::WriteThroughSymlink,
    Anomaly::ConflictingPaths,
    Anomaly::CasefoldConflict,
    Anomaly::Symlink,
    Anomaly::UnsupportedEntry,
    Anomaly::EntryTypeMismatch,
    Anomaly::DirectoryWithContents,
    Anomaly::UnicodePathMismatch,
    Anomaly::InvisibleCharacters,
    Anomaly::UnportableFilename
  ].freeze

  # When reading straight ahead. We have found these entries by going from one to the next, so they can't overlap
  RECOVERED_ENTRIES = [
    Anomaly::IncompleteRecovery,
    *(ENTRIES - [Anomaly::OverlappingEntries])
  ].freeze

  # Instead of the ones for the local header, if there is none
  MISSING_LOCAL_HEADER = [
    Anomaly::UnreadableLocalHeader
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
  MAX_RECORDED_PER_KIND = 100

  private_constant :MAX_RECORDED_PER_KIND

  # @return [Array<ZipKit::FileReader::Anomaly>] the ones we did not raise for
  attr_reader :anomalies

  # @param sanity_check[ZipKit::FileReader::SanityCheck] tells which anomalies raise, and which ones to look for
  def initialize(sanity_check)
    @sanity_check = sanity_check
    @anomalies = []
    @recorded = Hash.new { |h, anomaly_class| h[anomaly_class] = [] }
  end

  # @param anomaly_classes[Array<Class>] what to look for
  # @param facts[Hash] everything known about the archive at this point, see {ZipKit::FileReader::Anomaly.detect}
  # @raise [ZipKit::FileReader::SuspiciousArchive]
  # @return [void]
  def detect(anomaly_classes, **facts)
    anomaly_classes.each do |anomaly_class|
      next if ignores?(anomaly_class) || enough_of?(anomaly_class)
      anomaly_class.detect(**facts, **@sanity_check.settings_for(anomaly_class)) do |anomaly|
        raise ZipKit::FileReader::SuspiciousArchive.new(anomaly) if raises_on?(anomaly_class)
        record(anomaly)
        break if enough_of?(anomaly_class)
      end
    end
  end

  # Tells whether we can skip collecting the facts for an anomaly
  #
  # @param anomaly_class[Class]
  # @return [Boolean]
  def ignores?(anomaly_class)
    @sanity_check.reaction_to(anomaly_class) == :ignore
  end

  # @param anomaly_class[Class]
  # @return [Boolean]
  def raises_on?(anomaly_class)
    @sanity_check.reaction_to(anomaly_class) == :raise
  end

  private

  def enough_of?(anomaly_class)
    @recorded[anomaly_class].length >= MAX_RECORDED_PER_KIND
  end

  def record(anomaly)
    # We look for overlaps twice, and the second time we are going to find the same ones
    return if anomaly.entry && @recorded[anomaly.class].any? { |recorded| recorded.entry.equal?(anomaly.entry) }
    @recorded[anomaly.class] << anomaly
    @anomalies << anomaly
  end
end
