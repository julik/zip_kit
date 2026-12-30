module ArchiveAssertions
  # Is stricter than the FileReader defaults - the anomalies which normally only get recorded fail the assertion too.
  # Takes a String with the archive or an IO, and returns the entries.
  def assert_no_anomalies(archive)
    io = archive.is_a?(String) ? StringIO.new(archive.b) : archive
    entries = ZipKit::FileReader.read_zip_structure(io: io, validate: ZipKit::FileReader::SanityCheck.record_all)
    anomalies = entries.anomalies.to_a

    # The CRC32 and the actual sizes only get checked once all of the data has been read
    entries.each do |entry|
      reader = entry.extractor_from(io)
      reader.extract(512 * 1024) until reader.eof?
      anomalies += reader.anomalies
    end

    assert_equal [], anomalies.map { |anomaly| "#{anomaly.kind}: #{anomaly.message}" }
    entries
  end
end
