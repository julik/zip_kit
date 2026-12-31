# frozen_string_literal: true

# Something which is wrong with an archive, or odd about it. Every kind of anomaly is a subclass, which knows how to
# detect it and explains what it is:
#
#     Anomaly::PathTraversal.detect_all(entries: entries) #=> [#<PathTraversal ...>, ...]
#
# Some anomalies can harm the code which reads the archive or extracts the files, and `FileReader` raises
# {ZipKit::FileReader::SuspiciousArchive} when it finds one. The others do not affect us. Those only get recorded, and are
# available from {ZipKit::FileReader::Archive#anomalies}. Use a {ZipKit::FileReader::SanityCheck} to choose what happens for every one of them.
#
#     archive = FileReader.read_zip_structure(io: f)
#     archive.anomalies.each { |anomaly| logger.info { anomaly.message } }
#     archive.anomalies.grep(FileReader::Anomaly::LocalHeaderMismatch).map(&:entry)
#
# To add an anomaly, create a subclass and add it to the list for the stage of reading where everything
# it needs is available (see {ZipKit::FileReader::AnomalyDetector}).
class ZipKit::FileReader::Anomaly
  MAX_QUOTED_CHARACTERS = 128

  # Characters which `inspect` leaves as they are, but which would garble our message or can't be seen in it: C1 controls,
  # the line and paragraph separators, text direction controls and zero-width characters
  INVISIBLE_CHARACTERS = /[\u0080-\u009F\u2028\u2029\u202A-\u202E\u2066-\u2069\u200B\u2060\uFEFF]/

  private_constant :MAX_QUOTED_CHARACTERS, :INVISIBLE_CHARACTERS

  # @return [String] what is wrong, and what the attack would be if there is one
  attr_reader :message

  # @return [ZipKit::FileReader::ZipEntry, nil] the entry concerned, or nil if it is about the entire archive
  attr_reader :entry

  def initialize(message, entry: nil)
    @message = message
    @entry = entry
  end

  # @return [Symbol] the name to use with {SanityCheck}, `:path_traversal` for a `PathTraversal`
  def kind
    self.class.kind
  end

  class << self
    # @return [Symbol] the name to use with {SanityCheck}, `:path_traversal` for `PathTraversal`
    def kind
      name.split("::").last.gsub(/([A-Z]+)([A-Z][a-z])/, '\1_\2').gsub(/([a-z\d])([A-Z])/, '\1_\2').downcase.to_sym
    end

    # @return [Boolean] whether it can harm the reader, or the code which extracts the files
    def harmful?
      @harmful == true
    end

    # @return [Hash] the settings which can be adjusted with {SanityCheck}. They get passed to `detect` too
    def default_settings
      @default_settings || {}.freeze
    end

    # Finds the anomalies of this kind and yields them one by one, so that the caller can stop at the first one.
    #
    # What there is to know about the archive gets passed as keyword arguments, and a subclass picks the ones it needs. This
    # implementation is for subclasses which look at one entry at a time, they only need to provide `problem_with`
    #
    # @yieldparam anomaly[Anomaly]
    def detect(entries:, **)
      entries.each do |entry|
        message = problem_with(entry)
        yield new(message, entry: entry) if message
      end
    end

    # Same as `detect`, but returns all of the anomalies
    #
    # @return [Array<Anomaly>]
    def detect_all(**facts)
      [].tap { |found| detect(**facts) { |anomaly| found << anomaly } }
    end

    # Formats a filename for use in a message. What is not valid UTF-8 gets replaced with U+FFFD, so that the message can
    # be logged or stored. The length gets limited, since a filename can take up to 64 KB
    #
    # @param filename[String]
    # @return [String]
    def quote(filename)
      scrubbed = filename.dup.force_encoding(Encoding::UTF_8).scrub("\uFFFD")
      quoted = scrubbed[0, MAX_QUOTED_CHARACTERS].inspect.gsub(INVISIBLE_CHARACTERS) { |character| "\\u%04X" % character.ord }
      return quoted if scrubbed.length <= MAX_QUOTED_CHARACTERS
      "#{quoted}... (#{filename.bytesize} bytes)"
    end

    private

    def harmful!
      @harmful = true
    end

    def setting(name, default:)
      @default_settings = default_settings.merge(name => default).freeze
    end
  end
end

require_relative "anomalies/paths"
require_relative "anomalies/backslash_in_filename"
require_relative "anomalies/casefold_conflict"
require_relative "anomalies/checksum_mismatch"
require_relative "anomalies/competing_central_directories"
require_relative "anomalies/compression_bomb"
require_relative "anomalies/conflicting_paths"
require_relative "anomalies/directory_with_contents"
require_relative "anomalies/entry_type_mismatch"
require_relative "anomalies/excess_central_directory_entries"
require_relative "anomalies/excess_compressed_data"
require_relative "anomalies/excessive_uncompressed_size"
require_relative "anomalies/hidden_central_directory"
require_relative "anomalies/incomplete_recovery"
require_relative "anomalies/invisible_characters"
require_relative "anomalies/local_header_mismatch"
require_relative "anomalies/multiple_eocd_records"
require_relative "anomalies/eocd_comment_size_mismatch"
require_relative "anomalies/overlapping_entries"
require_relative "anomalies/oversized_central_directory"
require_relative "anomalies/path_traversal"
require_relative "anomalies/planted_central_directory"
require_relative "anomalies/redundant_path_component"
require_relative "anomalies/spoofed_entry_count"
require_relative "anomalies/spoofed_size"
require_relative "anomalies/symlink"
require_relative "anomalies/too_many_entries"
require_relative "anomalies/too_many_eocd_records"
require_relative "anomalies/uncompressed_size_mismatch"
require_relative "anomalies/unicode_path_mismatch"
require_relative "anomalies/unknown_filename_encoding"
require_relative "anomalies/unportable_filename"
require_relative "anomalies/unreadable_local_header"
require_relative "anomalies/unsafe_filename"
require_relative "anomalies/unsafe_symlink"
require_relative "anomalies/unsupported_entry"
require_relative "anomalies/write_through_symlink"
require_relative "anomalies/zip64_eocd_mismatch"
