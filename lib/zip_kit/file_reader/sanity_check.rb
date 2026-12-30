# frozen_string_literal: true

# Decides what {ZipKit::FileReader} does about every kind of {ZipKit::FileReader::Anomaly}: raise, record it in
# {ZipKit::FileReader::Archive#anomalies}, or not even look for it. Start with one of the stock ones and adjust it:
#
#     UPLOADS = FileReader::SanityCheck.default
#       .raise_on(:too_many_entries, limit: 10_000)
#       .raise_on(:excessive_uncompressed_size, limit: 5 * 1024**3)
#       .record(:unknown_filename_encoding)
#       .ignore(:casefold_conflict, :unportable_filename)
#
#     FileReader.read_zip_structure(io: f, validate: UPLOADS)
#
# What you do not mention stays as it was. A SanityCheck never changes, every method returns a new one - so it is safe to
# keep in a constant, and there is no way to turn off a check for everybody by accident.
#
# If you do not need to adjust anything, `validate:` takes these too:
#
# * `:raise` - same as {.default}
# * `:record` - same as {.record_all}
# * `:VERY_DANGEROUSLY_IGNORE` - same as {.very_dangerously_ignore_all}
#
# ## Anomalies which raise by default
#
# * `:overlapping_entries` - entries share bytes with each other or with the central directory
# * `:compression_bomb` - an entry or the archive expands to more than `max_ratio` times its size (200). Only looks at
#    what is larger than `threshold` bytes (100 MB), since small files which compress extremely well are common and harmless
# * `:excessive_uncompressed_size` - all the entries take more than `limit` bytes. There is no limit by default, set it to the
#    amount of storage you are prepared to spend
# * `:too_many_entries` - more than `limit` entries (500 thousand)
# * `:oversized_central_directory` - a central directory of more than `limit` bytes (128 MB). It gets read into memory in one go
# * `:spoofed_entry_count` - more entries than the central directory has room for
# * `:spoofed_size` - an entry declares sizes which are not possible
# * `:uncompressed_size_mismatch` - an entry inflates to more or less than it declares
# * `:checksum_mismatch` - the extracted data does not match the CRC32
# * `:planted_central_directory`, `:competing_central_directories`, `:too_many_eocd_records` - there is more than one
#    central directory which leads to files in the archive. Archives stored inside of the archive do not count
# * `:unreadable_local_header` - an entry is not where the central directory says it is, or its header is damaged. If this does not raise
#    the entry gets listed, but `extractor_from` raises {ZipKit::FileReader::LocalHeaderPending} for it
# * `:path_traversal` - a filename leads outside of the directory the archive gets unpacked to: absolute paths, drive letters, "~",
#    and "..", even if it is encoded or made of lookalike characters
# * `:write_through_symlink` - an entry would get written to wherever a symlink points
# * `:unsafe_filename` - a filename is empty, has control characters, or more than 30 combining characters in a row
# * `:backslash_in_filename` - some programs on Windows use a backslash as the directory separator. Record this to accept their
#    archives, and decide for yourself whether `a\b` is a file or a directory with a file in it
# * `:redundant_path_component` - a filename has empty or "." path components, like `./a` or `a//b`
# * `:unknown_filename_encoding` - a filename is neither ASCII nor valid UTF-8. Whether it is flagged as UTF-8 does not matter,
#    archives made on macOS do not have the flag. Record this to accept archives which use legacy encodings
# * `:conflicting_paths` - two entries unpack to the same path, or need a file to be a directory. Gets recorded when reading straight
#    ahead, since that also finds the entries which have been left out of the central directory
# * `:casefold_conflict` - same, but only on macOS and Windows: `Readme` and `README`, or `é` as one character and as `e` with an
#    accent. Archives made on Linux can have these for honest reasons, so ignore it if you do not unpack to such a filesystem
#
# ## Anomalies which get recorded by default, since they do not harm us
#
# * `:multiple_eocd_records`, `:eocd_comment_size_mismatch`, `:zip64_eocd_mismatch`, `:excess_central_directory_entries`, `:local_header_mismatch`,
#   `:unicode_path_mismatch`, `:entry_type_mismatch`, `:directory_with_contents`, `:invisible_characters`,
#   `:unportable_filename`, `:excess_compressed_data`, `:incomplete_recovery`
# * `:hidden_central_directory` - the archive says it is empty, but has another central directory which leads to files. You get an
#    empty archive even if you ignore this, only `read_zip_straight_ahead` can find what is not in the central directory
# * `:symlink` - an entry is a symlink. Zipped macOS applications have these. If you do not expect any, refuse them
#   with `SanityCheck.default.raise_on(:symlink)`
# * `:unsupported_entry` - an entry is encrypted, or uses a compression method we do not know. `extractor_from` raises
#    {ZipKit::FileReader::UnsupportedFeature} for it. Use `raise_on` to find out before you extract the others
class ZipKit::FileReader::SanityCheck
  Anomaly = ZipKit::FileReader::Anomaly

  # A symlink either leads to something in the archive or it does not, so SymlinkResolver always raises
  ANOMALIES = (Anomaly.constants.map { |name| Anomaly.const_get(name) }.grep(Class) - [Anomaly::UnsafeSymlink])
    .map { |anomaly_class| [anomaly_class.kind, anomaly_class] }.to_h.freeze

  private_constant :Anomaly, :ANOMALIES

  class << self
    # Raises for everything which can harm the reader or the code which extracts the files, and records the rest
    #
    # @return [SanityCheck]
    def default
      DEFAULT
    end

    # Looks for everything but never raises because of an anomaly. For looking into what is wrong with an archive.
    #
    # @return [SanityCheck]
    def record_all
      RECORD_ALL
    end

    # Does not look for anything. This is for when you know where the archive comes from, it is broken, and you have to get at whatever is
    # still in it. There are no limits either: a ZIP bomb _will_ go off, and filenames can lead anywhere.
    #
    # @return [SanityCheck]
    def very_dangerously_ignore_all
      IGNORE_ALL
    end

    # @param option[Symbol, SanityCheck] the value of the `validate:` option
    # @return [SanityCheck]
    def from(option)
      case option
      when self then option
      when :raise then default
      when :record then record_all
      when :VERY_DANGEROUSLY_IGNORE then very_dangerously_ignore_all
      else
        raise ArgumentError, "validate: must be :raise, :record, :VERY_DANGEROUSLY_IGNORE or a SanityCheck, but was #{option.inspect}"
      end
    end

    # @param kind[Symbol] the name of an anomaly
    # @return [Boolean] whether it is possible to choose what happens
    def adjustable?(kind)
      ANOMALIES.key?(kind)
    end
  end

  # @api private
  def initialize(fallback, reactions = {}, settings = {})
    @fallback = fallback
    @reactions = reactions.freeze
    @settings = settings.freeze
    freeze
  end

  # Raise {ZipKit::FileReader::SuspiciousArchive} for these. Works for the anomalies which only get recorded by default too.
  #
  # @param kinds[Array<Symbol>] names of anomalies
  # @param settings[Hash] adjusts the settings of the anomaly, if it has any. `nil` removes a limit
  # @return [SanityCheck] a new one
  def raise_on(*kinds, **settings)
    with(:raise, kinds, settings)
  end

  # Do not raise for these, but add them to {ZipKit::FileReader::Archive#anomalies}
  #
  # @param (see #raise_on)
  # @return (see #raise_on)
  def record(*kinds, **settings)
    with(:record, kinds, settings)
  end

  # Do not look for these at all
  #
  # @param kinds[Array<Symbol>] names of anomalies
  # @return [SanityCheck] a new one
  def ignore(*kinds)
    with(:ignore, kinds, {})
  end

  # @param anomaly[Symbol, Class] the name of an anomaly, or its class
  # @return [Symbol] `:raise`, `:record` or `:ignore`
  def reaction_to(anomaly)
    anomaly_class = resolve(anomaly)
    @reactions.fetch(anomaly_class) do
      (@fallback == :raise && !anomaly_class.harmful?) ? :record : @fallback
    end
  end

  # @param anomaly[Symbol, Class] the name of an anomaly, or its class
  # @return [Hash] the settings of the anomaly
  def settings_for(anomaly)
    anomaly_class = resolve(anomaly)
    @settings.fetch(anomaly_class) { anomaly_class.default_settings }
  end

  def inspect
    adjustments = @reactions.map { |anomaly_class, reaction| "#{anomaly_class.kind}: #{[reaction, *settings_for(anomaly_class).map { |k, v| "#{k}=#{v.inspect}" }].join(" ")}" }
    "#<#{self.class} #{[@fallback.inspect, *adjustments].join(", ")}>"
  end

  private

  def with(reaction, kinds, settings)
    raise ArgumentError, "Give the names of the anomalies, available are #{ANOMALIES.keys.inspect}" if kinds.empty?

    anomaly_classes = kinds.map { |kind| resolve(kind) }
    adjusted = anomaly_classes.map { |anomaly_class| [anomaly_class, settings_for(anomaly_class).merge(checked(settings, anomaly_class)).freeze] }.to_h
    self.class.new(@fallback, @reactions.merge(anomaly_classes.map { |anomaly_class| [anomaly_class, reaction] }.to_h), @settings.merge(adjusted))
  end

  def resolve(anomaly)
    return anomaly if anomaly.is_a?(Class) && anomaly < Anomaly
    ANOMALIES.fetch(anomaly) { raise ArgumentError, "Unknown anomaly #{anomaly.inspect}, available are #{ANOMALIES.keys.inspect}" }
  end

  def checked(settings, anomaly_class)
    settings.each do |name, value|
      unless anomaly_class.default_settings.key?(name)
        raise ArgumentError, "#{anomaly_class.kind.inspect} has no setting #{name.inspect}, available are #{anomaly_class.default_settings.keys.inspect}"
      end
      next if value.nil? || (value.is_a?(Numeric) && value >= 0)
      raise ArgumentError, "#{name} must be a non-negative number, or nil for no limit, but was #{value.inspect}"
    end
  end

  DEFAULT = new(:raise)
  RECORD_ALL = new(:record)
  IGNORE_ALL = new(:ignore)
  private_constant :DEFAULT, :RECORD_ALL, :IGNORE_ALL
end
