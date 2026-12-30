# frozen_string_literal: true

# A filename which refers to something else on Windows. These are common in honest archives made elsewhere.
class ZipKit::FileReader::Anomaly::UnportableFilename < ZipKit::FileReader::Anomaly
  # See https://learn.microsoft.com/en-us/windows/win32/fileio/naming-a-file
  DEVICE = %r{(?:\A|/)((?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9]|CONIN\$|CONOUT\$) *)(?:[.:/]|\z)}i
  # Except for "." and "..", those are up to RedundantPathComponent and PathTraversal
  TRAILING_DOT_OR_SPACE = %r{(?:[^/. ][. ]+|(?:\A|/) +)(?:/|\z)}
  private_constant :DEVICE, :TRAILING_DOT_OR_SPACE

  def self.problem_with(entry)
    name = entry.filename.b
    if (device = name[DEVICE, 1])
      "The filename #{quote(name)} refers to the device #{device.strip.upcase} on Windows, even with a file extension"
    elsif name.include?(":")
      "The filename #{quote(name)} contains a colon. On Windows what follows it is the name of an alternate data stream, " \
        "so this writes to a hidden part of another file or directory"
    elsif name.match?(TRAILING_DOT_OR_SPACE)
      "The filename #{quote(name)} has a path component which ends with a dot or a space. Windows drops those, so " \
        "this can be the same path as the one of another entry"
    end
  end
end
