# frozen_string_literal: true

require "unicode_normalize/tables"

# Converts filenames so that they can be compared as paths
module ZipKit::FileReader::Anomaly::Paths
  NEEDS_NORMALIZATION = %r{\A/|//|(?:\A|/)\.\.?(?:/|\z)}
  # The limit comes from the Stream-Safe Text Format, see https://unicode.org/reports/tr15/#Stream_Safe_Text_Format
  TOO_MANY_COMBINING_CHARACTERS = /\p{M}{31}/
  # HFS+ skips these when it compares filenames. APFS does not
  IGNORED_BY_HFS = /[\u200C-\u200F\u202A-\u202E\u206A-\u206F\uFEFF]/
  HANGUL_SYLLABLES = 0xAC00..0xD7A3
  private_constant :NEEDS_NORMALIZATION, :IGNORED_BY_HFS, :HANGUL_SYLLABLES

  module_function

  # Makes everything inside of "dir" sort right after "dir", by having the separator sort before any other byte. That way
  # comparing the neighbors is enough to find out what is inside of what. Storing every ancestor of every path (like
  # PathSet does) is quadratic for "a/a/a/a/..." - and a filename has room for 32 thousand of those.
  #
  # The filenames can be spelled differently if the checks for that have been disabled, so that gets evened out too.
  def sortable(filename)
    path = filename.b
    path.tr!("\\", "/")
    path = normalize(path) if path.match?(NEEDS_NORMALIZATION)
    path.chomp!("/")
    path.tr!("/\0", "\0/")
    path
  end

  # Tells whether a sortable path is inside of another
  def inside?(path, directory_path)
    path.start_with?(directory_path) && path.getbyte(directory_path.bytesize) == 0
  end

  # Finds the entries which can't all be unpacked: two with the same path, unless both are directories, and the ones which need
  # a file to be a directory.
  #
  # @param entries[Array<ZipKit::FileReader::ZipEntry>]
  # @param paths[Array<String>] the sortable path of every entry
  # @yieldparam first[ZipKit::FileReader::ZipEntry]
  # @yieldparam second[ZipKit::FileReader::ZipEntry] the entry which conflicts with the first
  # @yieldparam second_is_inside[Boolean] whether the second has to be placed inside of the first. If not, they have the same path
  # @yieldparam later[ZipKit::FileReader::ZipEntry] the one of the two which comes later in the archive
  def each_conflict(entries, paths)
    same_path_i = file_i = nil
    (0...entries.length).sort_by { |i| [paths[i], i] }.each do |i|
      if same_path_i && paths[i] == paths[same_path_i]
        first, second = entries.values_at(same_path_i, i)
        yield(first, second, false, second) unless named_as_directory?(first) && named_as_directory?(second)
      else
        same_path_i = i
      end

      if file_i && inside?(paths[i], paths[file_i])
        yield(entries[file_i], entries[i], true, entries[[file_i, i].max])
      elsif !named_as_directory?(entries[i])
        file_i = i
      end
    end
  end

  def named_as_directory?(entry)
    entry.filename.b.end_with?("/", "\\")
  end

  # Gives the same String for filenames which macOS treats as the same. APFS compares them in NFD and with full case folding, HFS+ also
  # uses NFD but folds fewer characters. NTFS only has a table of uppercase characters, so this finds a bit more than it needs to there.
  def fold(filename)
    name = filename.dup.force_encoding(Encoding::UTF_8)
    return name.b unless name.valid_encoding?
    return name.downcase if name.ascii_only?
    nfd(name.gsub(IGNORED_BY_HFS, "")).downcase(:fold)
  end

  # Does the same as `unicode_normalize(:nfd)`, which raises in every Ractor but the main one since it has a global cache,
  # see https://bugs.ruby-lang.org/issues/22293 - and takes quadratic time if there are lots of combining characters in a row
  def nfd(string)
    string.gsub(/[^\x00-\x7F]+/) do |characters|
      decomposed = characters.each_char.flat_map { |c| (UnicodeNormalize::DECOMPOSITION_TABLE[c] || decompose_hangul(c)).chars }
      with_marks = decomposed.chunk_while { |_, c| UnicodeNormalize::CLASS_TABLE[c] > 0 }
      with_marks.flat_map { |cluster| cluster.sort_by.with_index { |c, i| [UnicodeNormalize::CLASS_TABLE[c], i] } }.join
    end
  end

  # The syllables are not in the table since they can be computed, see https://www.unicode.org/versions/latest/core-spec/chapter-3/#G56669
  def decompose_hangul(character)
    return character unless HANGUL_SYLLABLES.cover?(character.ord)
    lead_and_vowel, trail = (character.ord - HANGUL_SYLLABLES.first).divmod(28)
    lead, vowel = lead_and_vowel.divmod(21)
    jamo = [0x1100 + lead, 0x1161 + vowel]
    jamo << 0x11A7 + trail if trail > 0
    jamo.pack("U*")
  end

  def normalize(path)
    path.split("/").each_with_object([]) { |component, components|
      case component
      when "", "." then next
      when ".." then components.pop
      else components << component
      end
    }.join("/")
  end
end
