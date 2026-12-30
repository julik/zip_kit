# frozen_string_literal: true

# A filename with a zero-width space, a word joiner or a byte order mark. The zero-width joiner and non-joiner do not
# count, since emoji and quite a few languages need them.
class ZipKit::FileReader::Anomaly::InvisibleCharacters < ZipKit::FileReader::Anomaly
  ZERO_WIDTH_CHARACTERS = /[\u200B\u2060\uFEFF]/
  private_constant :ZERO_WIDTH_CHARACTERS

  def self.problem_with(entry)
    name = entry.filename.dup.force_encoding(Encoding::UTF_8)
    return unless name.valid_encoding? && name.match?(ZERO_WIDTH_CHARACTERS)
    "The filename #{quote(name)} contains characters which are not visible"
  end
end
