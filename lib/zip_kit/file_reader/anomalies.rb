# frozen_string_literal: true

# Something unusual about an archive which does not get in the way of reading or extracting it with
# {ZipKit::FileReader}, but which other programs may interpret differently.
#
#     anomalies = []
#     entries = FileReader.read_zip_structure(io: f, anomalies: anomalies)
#     anomalies.each { |a| logger.info { a.message } }
#
# `kind` is a Symbol, `entry` is the {ZipKit::FileReader::ZipEntry} concerned, or `nil` if it is about the entire archive.
ZipKit::FileReader::Anomaly = Struct.new(:kind, :message, :entry)

# Passes the anomalies on to the object given by the caller
class ZipKit::FileReader::AnomalyReport
  # An archive can have hundreds of thousands of entries with something odd about each one
  MAX_PER_KIND = 100

  # @param destination[#<<, nil] where to send the anomalies to
  def initialize(destination)
    @destination = destination
    @counts = Hash.new(0)
  end

  # @return [Boolean] whether anybody is interested in the anomalies
  def wanted?
    !@destination.nil?
  end

  # @param kind[Symbol] what kind of anomaly it is
  # @param entry[ZipKit::FileReader::ZipEntry, nil] the entry it is about
  # @yieldreturn [String] the message, only gets called if the anomaly is going to be reported
  def add(kind, entry = nil)
    return if @destination.nil? || @counts[kind] >= MAX_PER_KIND
    @counts[kind] += 1
    @destination << ZipKit::FileReader::Anomaly.new(kind, yield, entry)
    nil
  end
end
