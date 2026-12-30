# frozen_string_literal: true

# A filename which leads outside of the directory the archive gets unpacked to
class ZipKit::FileReader::Anomaly::PathTraversal < ZipKit::FileReader::Anomaly
  harmful!

  DRIVE_LETTER = /\A[A-Za-z]:/
  # Without a slash it has to look like a username, since "~$report.docx" is a lock file of MS Office
  HOME_DIRECTORY = %r{\A~(?:[^/]*/|(?:[a-z_][a-z0-9_-]*)?\z)}i
  # Windows drops trailing dots and spaces, so there ".. " and "..." can turn into ".."
  PARENT_COMPONENT = %r{(?:\A|[/\\])(\.[. ]+)(?=[/\\]|\z)}
  # An absolute path, or one with a ".." component
  OUTSIDE_PATH = %r{\A[/\\]|(?:\A|[/\\])\.\.(?:[/\\]|\z)}
  # A dot, a slash and a backslash, including the ones which have been encoded more than once
  PERCENT_ENCODED_SEPARATORS = /%(?:25)*(2e|2f|5c)/i

  # Everything that NFKC normalization turns into dots and slashes, and the slashes which only look like one. A list, because
  # normalizing takes quadratic time if there are lots of combining characters in a row
  LOOKALIKES = {
    "\u2024" => ".", "\uFE52" => ".", "\uFF0E" => ".",
    "\u2025" => "..", "\uFE30" => "..",
    "\u2026" => "...", "\uFE19" => "...",
    "\uFF0F" => "/", "\u2044" => "/", "\u2215" => "/", "\u29F8" => "/",
    "\uFE68" => "\\", "\uFF3C" => "\\", "\u2216" => "\\", "\u29F5" => "\\"
  }.freeze
  LOOKALIKE = Regexp.union(LOOKALIKES.keys).freeze # only literals are frozen already, and Ractors need it

  private_constant :LOOKALIKES, :LOOKALIKE, :DRIVE_LETTER, :HOME_DIRECTORY, :PARENT_COMPONENT, :OUTSIDE_PATH, :PERCENT_ENCODED_SEPARATORS

  class << self
    def problem_with(entry)
      name = entry.filename.b
      problem_with_start(name) || problem_with_components(name) || problem_in_disguise(name)
    end

    private

    def problem_with_start(name)
      if name.start_with?("//", "\\\\")
        "The filename #{quote(name)} is a network (UNC) path. Unpacking it on Windows could write " \
          "to a server chosen by the attacker, and send that server the credentials of the current user."
      elsif name.start_with?("/", "\\")
        "The filename #{quote(name)} is an absolute path. Unpacking it could write anywhere on " \
          "the filesystem instead of the destination directory (\"Zip Slip\")."
      elsif name.match?(DRIVE_LETTER)
        "The filename #{quote(name)} starts with a drive letter. Unpacking it on Windows could write " \
          "to that drive instead of the destination directory (\"Zip Slip\")."
      elsif name.match?(HOME_DIRECTORY)
        "The filename #{quote(name)} starts with a reference to a home directory. `File.expand_path` " \
          "and shells replace it with an absolute path even when a destination directory is given, so unpacking it could overwrite " \
          "files such as \"~/.ssh/authorized_keys\"."
      end
    end

    def problem_with_components(name)
      component = name[PARENT_COMPONENT, 1]
      if component == ".."
        "The filename #{quote(name)} has a \"..\" path component (path traversal). Unpacking it could " \
          "write outside of the destination directory and overwrite configuration, code or keys (\"Zip Slip\")."
      elsif component
        "The filename #{quote(name)} has the path component #{quote(component)}. " \
          "Windows drops trailing dots and spaces, so this can become \"..\" after the path has been checked, and lead to a path traversal."
      end
    end

    # Neither of these means anything to a filesystem, but there is no honest reason to have them in an archive - and
    # filenames do get used in URLs, or converted to another encoding or form
    def problem_in_disguise(name)
      return if name.ascii_only? && !name.include?("%")

      revealed = name.gsub(PERCENT_ENCODED_SEPARATORS) { $1.hex.chr }
      revealed.force_encoding(Encoding::UTF_8)
      revealed = revealed.gsub(LOOKALIKE, LOOKALIKES) if !revealed.ascii_only? && revealed.valid_encoding?
      revealed = revealed.b
      return if revealed == name || !revealed.match?(OUTSIDE_PATH)

      "The filename #{quote(name)} turns into #{quote(revealed)} once it gets URL-decoded, or its Unicode characters get replaced with the ASCII ones they resemble, and " \
        "that leads outside of the destination directory. A path traversal is disguised like this to get past the checks done on the filename."
    end
  end
end
