# frozen_string_literal: true

# Decides which safety checks {ZipKit::FileReader} performs on an archive. All of the checks are on by
# default. You configure them with the `validate:` option of the reading methods:
#
#     FileReader.read_zip_structure(io: f)                                         # everything on
#     FileReader.read_zip_structure(io: f, validate: false)                        # everything off
#     FileReader.read_zip_structure(io: f, validate: {filename_encoding: false})   # all but one
#     FileReader.read_zip_structure(io: f, validate: {max_compression_ratio: 900}) # a different limit
#
# ## Checks (`true` or `false`)
#
# * `overlaps` - entries may not share bytes with each other or with the central directory
# * `sizes` - the declared sizes must be possible, and must match what the entry contains
# * `crc32` - the extracted data must match the CRC32 in the archive
# * `central_directory` - there must be just one central directory which leads to files in the archive, and it must
#    have enough room for the declared number of entries. Archives stored inside of the archive do not count
# * `path_traversal` - no entry may end up outside of the directory the archive gets unpacked to: no absolute
#    paths, no drive letters, no "~", no "..", not even encoded or in lookalike characters, and no writing through a symlink
# * `paths` - filenames may not be empty or have control characters, backslashes, empty and "." path components,
#    or more than 30 combining characters in a row
# * `filename_encoding` - filenames must be ASCII or valid UTF-8, whether they are flagged as UTF-8 or not (archives
#    made on macOS do not have the flag). Turn this off to accept archives which use legacy encodings, the
#    `path_traversal` and `paths` checks still apply to those
# * `duplicate_paths` - no two entries may unpack to the same path, or need a file to be a directory. Does not raise when
#    reading straight ahead, since that also finds the entries which have been removed from the central directory
#
# All of these are about things which can harm the reader, or the code which extracts the files. If something is
# odd but harmless to us it gets reported as an {ZipKit::FileReader::Anomaly} instead - and so does everything a disabled check finds.
#
# ## Limits (a number, or `nil` for no limit)
#
# * `max_compression_ratio` - how many times larger the uncompressed data may be than the compressed data
# * `compression_ratio_threshold` - the ratio only gets checked above this many uncompressed bytes, since
#    small files which compress extremely well are both common and harmless
# * `max_entries` - how many entries the archive may have
# * `max_central_directory_size` - how many bytes the central directory may take. It gets read into memory in one go
# * `max_total_uncompressed_size` - how many bytes all the entries may take when uncompressed. There is no
#    limit by default, set it to the amount of storage you are prepared to spend
class ZipKit::FileReader::Validation
  CHECKS = {
    overlaps: true,
    sizes: true,
    crc32: true,
    central_directory: true,
    path_traversal: true,
    paths: true,
    filename_encoding: true,
    duplicate_paths: true
  }.freeze

  LIMITS = {
    max_compression_ratio: 200,
    compression_ratio_threshold: 100 * 1024 * 1024,
    max_entries: 500_000,
    max_central_directory_size: 128 * 1024 * 1024,
    max_total_uncompressed_size: nil
  }.freeze

  # @param option[Boolean, Hash, Validation] the value of the `validate:` option
  # @return [Validation]
  def self.from(option)
    case option
    when self then option
    when true then new
    when false then new(**CHECKS.transform_values { false }, **LIMITS.transform_values { nil })
    when Hash then new(**option)
    else
      raise ArgumentError, "validate: must be true, false or a Hash of options, but was #{option.inspect}"
    end
  end

  def initialize(**options)
    unknown = options.keys - CHECKS.keys - LIMITS.keys
    if unknown.any?
      raise ArgumentError, "Unknown validation(s) #{unknown.inspect}, available are #{(CHECKS.keys + LIMITS.keys).inspect}"
    end

    options.each do |name, value|
      next if CHECKS.key?(name) ? [true, false].include?(value) : (value.nil? || (value.is_a?(Numeric) && value >= 0))
      raise ArgumentError, "#{name} must be #{CHECKS.key?(name) ? "true or false" : "a non-negative number or nil"}, but was #{value.inspect}"
    end

    @options = CHECKS.merge(LIMITS).merge(options).freeze
    @limits = @options.select { |name, _value| LIMITS.key?(name) }.freeze
    freeze
  end

  # @param option_name[Symbol] one of the checks or limits
  # @return [Boolean] whether the check has to be performed, or whether there is a limit
  def enabled?(option_name)
    value = @options.fetch(option_name)
    value != false && !value.nil?
  end

  # @return [Hash] all of the limits, with nil for the ones which are not set
  attr_reader :limits
end
