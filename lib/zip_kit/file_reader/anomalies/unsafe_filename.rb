# frozen_string_literal: true

# A filename which is empty, disguises itself, or can be spelled in several ways. If it leads outside of the
# directory the archive gets unpacked to it is a {PathTraversal}.
class ZipKit::FileReader::Anomaly::UnsafeFilename < ZipKit::FileReader::Anomaly
  governed_by :paths

  CONTROL_CHARACTERS = /[\x00-\x1F\x7F]/
  # C1 controls, and the line and paragraph separators
  UNICODE_CONTROL_CHARACTERS = /[\u0080-\u009F\u2028\u2029]/
  # Only embeddings, overrides and isolates. The LRM, RLM and ALM marks do occur in honest
  # Hebrew and Arabic filenames, and can't reorder the ASCII letters of a file extension
  BIDI_CONTROLS = /[\u202A-\u202E\u2066-\u2069]/
  CURRENT_DIRECTORY_COMPONENT = %r{(?:\A|/)\.(?=/|\z)}

  private_constant :CONTROL_CHARACTERS, :UNICODE_CONTROL_CHARACTERS, :BIDI_CONTROLS, :CURRENT_DIRECTORY_COMPONENT

  class << self
    def problem_with(entry)
      name = entry.filename.b
      problem_with_bytes(name) || problem_with_characters(name.force_encoding(Encoding::UTF_8))
    end

    private

    def problem_with_bytes(name)
      if name.empty?
        "An entry has an empty filename. Joined to a destination directory it gives the " \
          "directory itself, so unpacking the entry could replace that directory or change its permissions."
      elsif name.include?("\0")
        "The filename #{quote(name)} contains a NUL byte. Code written in C stops reading at " \
          "the NUL while other code does not, so a filename can pass a check as \"shell.php\\0.jpg\" and get written as \"shell.php\"."
      elsif (character = name[CONTROL_CHARACTERS])
        "The filename #{quote(name)} contains the control character 0x#{"%02X" % character.ord}. " \
          "Control characters can disguise a filename, forge lines in logs or in file listings, and send escape sequences to a terminal."
      elsif name.include?("\\")
        "The filename #{quote(name)} contains a backslash. It is a directory separator on Windows but " \
          "a normal character elsewhere, so the same entry ends up in different places. The ZIP specification only permits forward slashes."
      elsif name.include?("//")
        "The filename #{quote(name)} has an empty path component. The same file can be " \
          "spelled in several ways like this, which defeats checks for duplicate and forbidden paths."
      elsif name.match?(CURRENT_DIRECTORY_COMPONENT)
        "The filename #{quote(name)} has a \".\" path component. The same file can be " \
          "spelled in several ways like this, which defeats checks for duplicate and forbidden paths."
      end
    end

    def problem_with_characters(name)
      return if name.ascii_only? || !name.valid_encoding? # In a legacy encoding these bytes are something else

      if (character = name[UNICODE_CONTROL_CHARACTERS])
        "The filename #{quote(name)} contains the control character U+#{"%04X" % character.ord}. " \
          "Control characters can disguise a filename, forge lines in logs or in file listings, and send escape sequences to a terminal."
      elsif (character = name[BIDI_CONTROLS])
        "The filename #{quote(name)} contains the text direction control U+#{"%04X" % character.ord}. " \
          "It changes the order in which the characters are displayed, so an executable can be made to look like a document: " \
          "\"invoice\\u202Efdp.exe\" is displayed as \"invoiceexe.pdf\"."
      elsif name.match?(ZipKit::FileReader::Anomaly::Paths::TOO_MANY_COMBINING_CHARACTERS)
        "The filename #{quote(name)} has more than 30 combining characters in a row, and no language needs that many. " \
          "Normalizing such text takes time proportional to the square of its length, so a single filename can keep a program busy for minutes."
      end
    end
  end
end
