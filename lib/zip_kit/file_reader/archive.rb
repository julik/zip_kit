# frozen_string_literal: true

# What {ZipKit::FileReader} has found in an archive: the entries, and everything which is odd about it.
#
#     archive = FileReader.read_zip_structure(io: f)
#     archive.anomalies.each { |anomaly| logger.info { anomaly.message } }
#     archive.select(&:file?).each { |entry| ... }
#
# It is Enumerable, and can be used like the Array of entries in most of the places where one is expected.
class ZipKit::FileReader::Archive
  include Enumerable

  # @return [Array<ZipKit::FileReader::ZipEntry>] the entries, in the order they are listed in the archive
  attr_reader :entries

  # @return [Array<ZipKit::FileReader::Anomaly>] what is odd about the archive but did not make the reader raise. This
  #   includes what the checks you have turned off have found. At most 100 of every kind.
  attr_reader :anomalies

  # @param entries[Array<ZipKit::FileReader::ZipEntry>]
  # @param anomalies[Array<ZipKit::FileReader::Anomaly>]
  def initialize(entries, anomalies)
    @entries = entries.freeze
    @anomalies = anomalies.freeze
  end

  # @yieldparam entry[ZipKit::FileReader::ZipEntry]
  # @return [Enumerator, self]
  def each(&blk)
    return enum_for(:each) { length } unless blk
    @entries.each(&blk)
    self
  end

  # Same as `Array#[]`
  def [](*index)
    @entries[*index]
  end

  # Same as `Array#last`
  def last(*n)
    @entries.last(*n)
  end

  # @return [Integer] the number of entries
  def length
    @entries.length
  end
  alias_method :size, :length

  # @return [Boolean] whether there are no entries
  def empty?
    @entries.empty?
  end

  # Permits `first, second = archive` and `other_entries + archive`
  #
  # @return [Array<ZipKit::FileReader::ZipEntry>]
  def to_ary
    @entries.dup
  end
  alias_method :to_a, :to_ary

  # An archive can have a lot of entries, and all of them would end up in the messages of a NoMethodError
  def inspect
    "#<#{self.class} entries=#{length} anomalies=#{anomalies.length}>"
  end
end
