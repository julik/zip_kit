# frozen_string_literal: true

require "unicode_normalize/tables"

# Converts Strings to the Unicode normalization form D, with all characters taken apart as far as possible. The result is
# the same as with `unicode_normalize(:nfd)`, but that one only works in the main Ractor since it has a global cache - see
# https://bugs.ruby-lang.org/issues/22293 - and takes quadratic time if there are lots of combining characters in a row
module ZipKit::NFD
  HANGUL_SYLLABLES = 0xAC00..0xD7A3
  private_constant :HANGUL_SYLLABLES

  class << self
    # @param string[String] a valid UTF-8 String
    # @return [String]
    def call(string)
      string.gsub(/[^\x00-\x7F]+/) do |characters|
        decomposed = characters.each_char.flat_map { |c| (UnicodeNormalize::DECOMPOSITION_TABLE[c] || decompose_hangul(c)).chars }
        with_marks = decomposed.chunk_while { |_, c| UnicodeNormalize::CLASS_TABLE[c] > 0 }
        with_marks.flat_map { |cluster| cluster.sort_by.with_index { |c, i| [UnicodeNormalize::CLASS_TABLE[c], i] } }.join
      end
    end

    private

    # The syllables are not in the table since they can be computed, see https://www.unicode.org/versions/latest/core-spec/chapter-3/#G56669
    def decompose_hangul(character)
      return character unless HANGUL_SYLLABLES.cover?(character.ord)
      lead_and_vowel, trail = (character.ord - HANGUL_SYLLABLES.first).divmod(28)
      lead, vowel = lead_and_vowel.divmod(21)
      jamo = [0x1100 + lead, 0x1161 + vowel]
      jamo << 0x11A7 + trail if trail > 0
      jamo.pack("U*")
    end
  end
end
