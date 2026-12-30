# frozen_string_literal: true

# A local header which says something else than the central directory entry. We only use the latter.
class ZipKit::FileReader::Anomaly::LocalHeaderMismatch < ZipKit::FileReader::Anomaly
  # @param entry[ZipKit::FileReader::ZipEntry] what is in the central directory
  # @param local_header[ZipKit::FileReader::ZipEntry] what is in the local header
  def self.detect(entry:, local_header:, **)
    fields = [["filename", quote(entry.filename), quote(local_header.filename)]] if entry.filename != local_header.filename
    fields ||= []
    fields << ["storage mode", entry.storage_mode, local_header.storage_mode]

    # With a data descriptor the sizes are not known when the local header gets written
    unless local_header.uses_data_descriptor?
      fields << ["compressed size", entry.compressed_size, local_header.compressed_size]
      fields << ["uncompressed size", entry.uncompressed_size, local_header.uncompressed_size]
    end

    differences = fields.reject { |_name, central, local| central == local }.map { |name, central, local| "the #{name} is #{central}, but #{local} in the local header" }
    return if differences.empty?
    yield new("Going by the central directory, which is what we use for the entry #{quote(entry.filename)}, #{differences.join(", and ")}", entry: entry)
  end
end
