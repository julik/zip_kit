# frozen_string_literal: true

# Checks what the entries of an archive would do to the filesystem if they were unpacked: where they
# would end up, and whether they would overwrite one another. It never reads from the archive.
#
# Some things are deliberately let through, because honest archives contain them:
#
# * the same directory listed more than once. Creating a directory is idempotent and there is no content
#   to disagree about - and tools which merge archives (JARs, for instance) produce these a lot
# * filenames which only differ in case or in Unicode normalization, which do collide on macOS and Windows. We
#   do report those as an anomaly
# * filenames which are only special on Windows, such as `aux.c` or `12:30.log`
class ZipKit::FileReader::EntryAttributeChecks
  MAX_QUOTED_BYTES = 128

  DRIVE_LETTER = /\A[A-Za-z]:/
  HOME_DIRECTORY = %r{\A~[^/]*/}
  CONTROL_CHARACTERS = /[\x00-\x1F\x7F]/
  CURRENT_DIRECTORY_COMPONENT = %r{(?:\A|/)\.(?=/|\z)}
  # Windows drops trailing dots and spaces, so there ".. " and "..." can turn into ".."
  PARENT_COMPONENT = %r{(?:\A|[/\\])(\.[. ]+)(?=[/\\]|\z)}
  # An absolute path, or one with a ".." component
  OUTSIDE_PATH = %r{\A[/\\]|(?:\A|[/\\])\.\.(?:[/\\]|\z)}
  # A dot, a slash and a backslash, including the ones which have been encoded more than once
  PERCENT_ENCODED_SEPARATORS = /%(?:25)*(2e|2f|5c)/i
  # C1 controls, and the line and paragraph separators
  UNICODE_CONTROL_CHARACTERS = /[\u0080-\u009F\u2028\u2029]/
  # Only embeddings, overrides and isolates. The LRM, RLM and ALM marks do occur in honest
  # Hebrew and Arabic filenames, and can't reorder the ASCII letters of a file extension
  BIDI_CONTROLS = /[\u202A-\u202E\u2066-\u2069]/
  NEEDS_NORMALIZATION = %r{\A/|//|(?:\A|/)\.\.?(?:/|\z)}

  # Zero-width space, word joiner and byte order mark. The zero-width joiner and non-joiner are
  # not in here, since emoji and quite a few languages need them
  ZERO_WIDTH_CHARACTERS = /[\u200B\u2060\uFEFF]/

  # What we escape in messages
  INVISIBLE_CHARACTERS = Regexp.union(UNICODE_CONTROL_CHARACTERS, BIDI_CONTROLS, ZERO_WIDTH_CHARACTERS)

  UTF8_FLAG = 0x0800

  private_constant(*constants(false))

  # @param validation[ZipKit::FileReader::Validation] tells which checks to perform
  # @param report[ZipKit::FileReader::AnomalyReport] receives what is odd, but not dangerous
  def initialize(validation, report)
    @report = report
    @check_path_traversal = validation.check?(:path_traversal)
    @check_paths = validation.check?(:paths)
    @check_filename_encoding = validation.check?(:filename_encoding)
    @check_duplicate_paths = validation.check?(:duplicate_paths)
  end

  # @param entries[Array<ZipKit::FileReader::ZipEntry>] all the entries of the archive
  # @raise [ZipKit::FileReader::SuspiciousArchive] if one of the entries looks dangerous to unpack
  # @return [nil]
  def check!(entries)
    entries.each do |entry|
      check_path_traversal(entry) if @check_path_traversal
      check_path(entry) if @check_paths
      check_filename_encoding(entry) if @check_filename_encoding
      check_unicode_controls(entry) if @check_paths
      compare_type_with_filename(entry)
    end
    check_writes_through_symlinks(entries) if @check_path_traversal
    check_duplicate_paths(entries) if @check_duplicate_paths
    report_similar_filenames(entries) if @report.wanted?
    nil
  end

  private

  def check_path(entry)
    name = entry.filename.b
    if name.empty?
      suspicious!(:paths, entry, "An entry has an empty filename. Joined to a destination directory it gives the " \
        "directory itself, so unpacking the entry could replace that directory or change its permissions.")
    end

    check_control_characters(entry, name)
    check_separators(entry, name)
  end

  def check_control_characters(entry, name)
    character = name[CONTROL_CHARACTERS]
    return unless character

    if character == "\0"
      suspicious!(:paths, entry, "The filename #{quote(entry)} contains a NUL byte. Code written in C stops reading at " \
        "the NUL while other code does not, so a filename can pass a check as \"shell.php\\0.jpg\" and get written as \"shell.php\".")
    end
    suspicious!(:paths, entry, "The filename #{quote(entry)} contains the control character 0x#{"%02X" % character.ord}. " \
      "Control characters can disguise a filename, forge lines in logs or in file listings, and send escape sequences to a terminal.")
  end

  def check_separators(entry, name)
    if name.include?("\\")
      suspicious!(:paths, entry, "The filename #{quote(entry)} contains a backslash. It is a directory separator on Windows but " \
        "a normal character elsewhere, so the same entry ends up in different places. The ZIP specification only permits forward slashes.")
    end

    if name.include?("//")
      suspicious!(:paths, entry, "The filename #{quote(entry)} has an empty path component. The same file can be " \
        "spelled in several ways like this, which defeats checks for duplicate and forbidden paths.")
    end

    if name.match?(CURRENT_DIRECTORY_COMPONENT)
      suspicious!(:paths, entry, "The filename #{quote(entry)} has a \".\" path component. The same file can be " \
        "spelled in several ways like this, which defeats checks for duplicate and forbidden paths.")
    end
  end

  # Any way to end up outside of the directory the archive gets unpacked to
  def check_path_traversal(entry)
    name = entry.filename.b
    check_relative(entry, name)
    check_parent_components(entry, name)
    check_disguised_traversal(entry, name)
  end

  def check_relative(entry, name)
    if name.start_with?("//", "\\\\")
      suspicious!(:path_traversal, entry, "The filename #{quote(entry)} is a network (UNC) path. Unpacking it on Windows could write " \
        "to a server chosen by the attacker, and send that server the credentials of the current user.")
    elsif name.start_with?("/", "\\")
      suspicious!(:path_traversal, entry, "The filename #{quote(entry)} is an absolute path. Unpacking it could write anywhere on " \
        "the filesystem instead of the destination directory (\"Zip Slip\").")
    elsif name.match?(DRIVE_LETTER)
      suspicious!(:path_traversal, entry, "The filename #{quote(entry)} starts with a drive letter. Unpacking it on Windows could write " \
        "to that drive instead of the destination directory (\"Zip Slip\").")
    elsif name.match?(HOME_DIRECTORY)
      suspicious!(:path_traversal, entry, "The filename #{quote(entry)} starts with a reference to a home directory. `File.expand_path` " \
        "and shells replace it with an absolute path even when a destination directory is given, so unpacking it could overwrite " \
        "files such as \"~/.ssh/authorized_keys\".")
    end
  end

  def check_parent_components(entry, name)
    component = name[PARENT_COMPONENT, 1]
    return unless component

    if component == ".."
      suspicious!(:path_traversal, entry, "The filename #{quote(entry)} has a \"..\" path component (path traversal). Unpacking it could " \
        "write outside of the destination directory and overwrite configuration, code or keys (\"Zip Slip\").")
    end
    suspicious!(:path_traversal, entry, "The filename #{quote(entry)} has the path component #{component.byteslice(0, MAX_QUOTED_BYTES).inspect}. " \
      "Windows drops trailing dots and spaces, so this can become \"..\" after the path has been checked, and lead to a path traversal.")
  end

  # Neither of these means anything to a filesystem, but there is no honest reason to have them in an archive - and
  # filenames do get used in URLs, or normalized to compatibility characters
  def check_disguised_traversal(entry, name)
    return if name.ascii_only? && !name.include?("%")

    revealed = name.gsub(PERCENT_ENCODED_SEPARATORS) { $1.hex.chr }
    revealed.force_encoding(Encoding::UTF_8)
    revealed = revealed.unicode_normalize(:nfkc) if !revealed.ascii_only? && revealed.valid_encoding?
    revealed = revealed.b
    return if revealed == name || !revealed.match?(OUTSIDE_PATH)

    suspicious!(:path_traversal, entry, "The filename #{quote(entry)} turns into #{revealed.byteslice(0, MAX_QUOTED_BYTES).inspect} once it gets " \
      "URL-decoded or its Unicode characters get normalized, and that leads outside of the destination directory. A path traversal " \
      "is disguised like this to get past the checks done on the filename.")
  end

  # Writing to "link/f" writes to wherever "link" points, and so does writing to another entry called "link". On macOS and
  # Windows "LINK/f" does the same.
  def check_writes_through_symlinks(entries)
    return if entries.none?(&:symlink?)

    # Once sorted, everything which is inside of "link" comes right after it - see `check_duplicate_paths`
    keys = entries.map { |entry| sortable_path(fold(entry.filename)) }
    order = (0...entries.length).sort_by { |i| [keys[i], entries[i].symlink? ? 0 : 1] }
    link_i = nil
    order.each do |i|
      if link_i && keys[i].start_with?(keys[link_i]) && [nil, 0].include?(keys[i].getbyte(keys[link_i].bytesize))
        suspicious!(:path_traversal, entries[i], "The entry #{quote(entries[i])} would get written _through_ the symbolic link #{quote(entries[link_i])}. " \
          "If the link points to \"/etc\", for example, this overwrites a file in \"/etc\" even though neither filename looks dangerous.")
      end
      link_i = i if entries[i].symlink?
    end
  end

  # Gives the same String for filenames which macOS and Windows treat as the same
  def fold(filename)
    name = filename.dup.force_encoding(Encoding::UTF_8)
    return name.b unless name.valid_encoding?
    name = name.unicode_normalize(:nfc) unless name.ascii_only?
    name.downcase(:fold)
  end

  def check_filename_encoding(entry)
    name = entry.filename.b
    return if name.ascii_only?

    name.force_encoding(Encoding::UTF_8)
    return if name.valid_encoding?

    if utf8_flag?(entry)
      suspicious!(:filename_encoding, entry, "The filename #{quote(entry)} is declared to be UTF-8 but is not valid UTF-8. Lenient decoders " \
        "can turn invalid sequences into characters such as \"/\" or \".\" (for example, from the overlong encoding 0xC0 0xAF), " \
        "which hides a path traversal from checks done on the raw bytes.")
    end
    suspicious!(:filename_encoding, entry, "The filename #{quote(entry)} is neither ASCII nor valid UTF-8, and nothing in the archive " \
      "tells which encoding it is in. Once it gets converted using a wrong guess, the filename that gets written " \
      "is not the filename that has been checked.")
  end

  def check_unicode_controls(entry)
    name = entry.filename.dup.force_encoding(Encoding::UTF_8)
    return if name.ascii_only? || !name.valid_encoding? # In a legacy encoding these bytes are something else

    if (character = name[UNICODE_CONTROL_CHARACTERS])
      suspicious!(:paths, entry, "The filename #{quote(entry)} contains the control character U+#{"%04X" % character.ord}. " \
        "Control characters can disguise a filename, forge lines in logs or in file listings, and send escape sequences to a terminal.")
    end

    if (character = name[BIDI_CONTROLS])
      suspicious!(:paths, entry, "The filename #{quote(entry)} contains the text direction control U+#{"%04X" % character.ord}. " \
        "It changes the order in which the characters are displayed, so an executable can be made to look like a document: " \
        "\"invoice\\u202Efdp.exe\" is displayed as \"invoiceexe.pdf\".")
    end
  end

  # We go by the filename
  def compare_type_with_filename(entry)
    return unless entry.ambiguous_type?
    @report.add(:entry_type_mismatch, entry) do
      if directory?(entry)
        "The entry #{quote(entry)} is a file according to its attributes, but its filename has a trailing slash"
      else
        "The entry #{quote(entry)} is a directory according to its attributes, but its filename has no trailing slash"
      end
    end
  end

  def report_similar_filenames(entries)
    seen = {}
    entries.each do |entry|
      name = entry.filename.dup.force_encoding(Encoding::UTF_8)
      next unless name.valid_encoding?

      if name.match?(ZERO_WIDTH_CHARACTERS)
        @report.add(:invisible_characters, entry) { "The filename #{quote(entry)} contains characters which are not visible" }
      end

      similar = (seen[fold(name)] ||= entry)
      next if similar.filename.b == entry.filename.b
      @report.add(:similar_filenames, entry) do
        "The filenames #{quote(similar)} and #{quote(entry)} only differ in case or in how their characters are composed, " \
          "so on macOS and Windows one of them will overwrite the other"
      end
    end
  end

  # PathSet stores every ancestor of every path, which is quadratic for "a/a/a/a/..." - and a filename
  # has room for 32 thousand of those. Sorting does not need the ancestors: if the separator sorts before
  # any other byte, everything inside "dir" comes right after "dir", and comparing the neighbors is enough.
  def check_duplicate_paths(entries)
    keys = entries.map { |entry| sortable_path(entry.filename) }
    (0...entries.length).sort_by { |i| keys[i] }.each_cons(2) do |i, j|
      key, next_key = keys[i], keys[j]
      next unless next_key.start_with?(key)

      if key.bytesize == next_key.bytesize
        first, second = entries.values_at(*[i, j].minmax)
        next if directory?(first) && directory?(second)
        same_path!(first, second)
      elsif next_key.getbyte(key.bytesize) == 0 && !directory?(entries[i])
        file_used_as_directory!(entries[i], entries[j], entries[[i, j].max])
      end
    end
  end

  def same_path!(first, second)
    if directory?(first) || directory?(second)
      suspicious!(:duplicate_paths, second, "The entries #{quote(first)} and #{quote(second)} have the same path, but one is a file and " \
        "the other is a directory. What gets unpacked depends on the program, and one of them may replace the other after it has been checked.")
    end
    suspicious!(:duplicate_paths, second, "The path of the entry #{quote(second)} is already used by the entry #{quote(first)}. Some " \
      "programs use the first of such entries and others the last, so a harmless file can be shown to a scanner " \
      "while a malicious one gets unpacked over it.")
  end

  def file_used_as_directory!(file, nested, offending_entry)
    suspicious!(:duplicate_paths, offending_entry, "The entry #{quote(file)} is not a directory, but the entry #{quote(nested)} has to be " \
      "placed inside of it. To unpack both a program has to replace one with the other, and if the first one is " \
      "a symbolic link the second one gets written to wherever that link points.")
  end

  # With the `paths` check disabled we can encounter different spellings of the same path here
  def sortable_path(filename)
    path = filename.b
    path.tr!("\\", "/")
    path = normalize(path) if path.match?(NEEDS_NORMALIZATION)
    path.chomp!("/")
    path.tr!("/\0", "\0/")
    path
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

  def directory?(entry)
    entry.filename.b.end_with?("/", "\\")
  end

  def utf8_flag?(entry)
    entry.gp_flags & UTF8_FLAG == UTF8_FLAG
  end

  def suspicious!(check, entry, message)
    raise ZipKit::FileReader::SuspiciousArchive.new(message, check: check, entry: entry)
  end

  # `inspect` leaves the text direction controls as they are, and they would then garble our message
  def quote(entry)
    name = entry.filename.byteslice(0, MAX_QUOTED_BYTES)
    name.force_encoding(Encoding::UTF_8)
    name.force_encoding(Encoding::BINARY) unless name.valid_encoding? || utf8_flag?(entry)
    quoted = name.inspect.gsub(INVISIBLE_CHARACTERS) { |character| "\\u%04X" % character.ord }
    return quoted if entry.filename.bytesize <= MAX_QUOTED_BYTES
    "#{quoted}... (#{entry.filename.bytesize} bytes)"
  end
end
