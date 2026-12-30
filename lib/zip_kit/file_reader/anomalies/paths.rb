# frozen_string_literal: true

# Converts filenames so that they can be compared as paths
module ZipKit::FileReader::Anomaly::Paths
  NEEDS_NORMALIZATION = %r{\A/|//|(?:\A|/)\.\.?(?:/|\z)}
  # The limit comes from the Stream-Safe Text Format, see https://unicode.org/reports/tr15/#Stream_Safe_Text_Format
  TOO_MANY_COMBINING_CHARACTERS = /\p{M}{31}/
  private_constant :NEEDS_NORMALIZATION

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

  # Gives the same String for filenames which macOS and Windows treat as the same
  def fold(filename)
    name = filename.dup.force_encoding(Encoding::UTF_8)
    return name.b unless name.valid_encoding?
    # Takes quadratic time for combining characters in a row. UnsafeFilename does not permit those, but it can be turned off
    name = name.unicode_normalize(:nfc) unless name.ascii_only? || name.match?(TOO_MANY_COMBINING_CHARACTERS)
    name.downcase(:fold)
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
