# frozen_string_literal: true

# A filename which is neither ASCII nor UTF-8. Whether it has been flagged as UTF-8 does not matter, since archives made on
# macOS do not have the flag.
class ZipKit::FileReader::Anomaly::UnknownFilenameEncoding < ZipKit::FileReader::Anomaly
  governed_by :filename_encoding

  UTF8_FLAG = 0x0800
  private_constant :UTF8_FLAG

  def self.problem_with(entry)
    return if entry.filename.dup.force_encoding(Encoding::UTF_8).valid_encoding?

    if entry.gp_flags & UTF8_FLAG == UTF8_FLAG
      "The filename #{quote(entry.filename)} is declared to be UTF-8 but is not valid UTF-8. Lenient decoders " \
        "can turn invalid sequences into characters such as \"/\" or \".\" (for example, from the overlong encoding 0xC0 0xAF), " \
        "which hides a path traversal from checks done on the raw bytes."
    else
      "The filename #{quote(entry.filename)} is neither ASCII nor valid UTF-8, and nothing in the archive " \
        "tells which encoding it is in. Once it gets converted using a wrong guess, the filename that gets written " \
        "is not the filename that has been checked."
    end
  end
end
