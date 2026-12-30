# frozen_string_literal: true

# Checks what the entries of an archive would do to the filesystem if they were unpacked: where they
# would end up, whether they would overwrite one another, and what kind of filesystem object they
# would create. It only looks at the filenames and attributes, and never reads from the archive.
#
# Entries recovered from local headers have no attributes, so only their filenames get checked.
#
# Some things are deliberately let through, because honest archives contain them:
#
# * the same directory listed more than once. Creating a directory is idempotent and there is no content
#   to disagree about - and tools which merge archives (JARs, for instance) produce these a lot
# * filenames which only differ in case or in Unicode normalization, which do collide on macOS and Windows
# * filenames which are only special on Windows, such as `aux.c` or `12:30.log`
class ZipKit::FileReader::EntryAttributeChecks
  MAX_QUOTED_BYTES = 128

  DRIVE_LETTER = /\A[A-Za-z]:/
  HOME_DIRECTORY = %r{\A~[^/]*/}
  CONTROL_CHARACTERS = /[\x00-\x1F\x7F]/
  # Windows drops trailing dots and spaces, so there ".. " and "..." can turn into ".." or "."
  DOT_COMPONENT = %r{(?:\A|/)(\.[. ]*)(?=/|\z)}
  # C1 controls, and the line and paragraph separators
  UNICODE_CONTROL_CHARACTERS = /[\u0080-\u009F\u2028\u2029]/
  # Only embeddings, overrides and isolates. The LRM, RLM and ALM marks do occur in honest
  # Hebrew and Arabic filenames, and can't reorder the ASCII letters of a file extension
  BIDI_CONTROLS = /[\u202A-\u202E\u2066-\u2069]/
  INVISIBLE_CHARACTERS = Regexp.union(UNICODE_CONTROL_CHARACTERS, BIDI_CONTROLS)
  NEEDS_NORMALIZATION = %r{\A/|//|(?:\A|/)\.\.?(?:/|\z)}

  UTF8_FLAG = 0x0800

  # 3 is Unix and 19 is macOS
  UNIX_HOSTS = [3, 19].freeze

  TYPE_MASK = 0o170000
  TYPE_SYMLINK = 0o120000
  TYPE_DIRECTORY = 0o040000
  TYPE_FILE = 0o100000
  SPECIAL_TYPES = {
    0o010000 => "a named pipe (FIFO)",
    0o020000 => "a character device",
    0o060000 => "a block device",
    0o140000 => "a socket"
  }.freeze
  KNOWN_TYPES = [TYPE_SYMLINK, TYPE_DIRECTORY, TYPE_FILE, *SPECIAL_TYPES.keys].freeze

  SPECIAL_BITS = {
    0o4000 => "setuid",
    0o2000 => "setgid",
    0o1000 => "sticky"
  }.freeze

  private_constant(*constants(false))

  # @param validation[ZipKit::FileReader::Validation] tells which checks to perform
  # @param report[ZipKit::FileReader::AnomalyReport] receives what is odd, but not dangerous
  def initialize(validation, report)
    @report = report
    @check_paths = validation.check?(:paths)
    @check_filename_encoding = validation.check?(:filename_encoding)
    @check_duplicate_paths = validation.check?(:duplicate_paths)
    @check_symlinks = validation.check?(:symlinks)
    @check_permissions = validation.check?(:permissions)
  end

  # @param entries[Array<ZipKit::FileReader::ZipEntry>] all the entries of the archive
  # @raise [ZipKit::FileReader::SuspiciousArchive] if one of the entries looks dangerous to unpack
  # @return [nil]
  def check!(entries)
    entries.each do |entry|
      check_path(entry) if @check_paths
      check_filename_encoding(entry) if @check_filename_encoding
      check_unicode_controls(entry) if @check_paths
      check_symlink(entry) if @check_symlinks
      check_permissions(entry) if @check_permissions
      compare_type_with_filename(entry)
    end
    check_duplicate_paths(entries) if @check_duplicate_paths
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
    check_relative(entry, name)
    check_components(entry, name)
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

  def check_relative(entry, name)
    if name.start_with?("//", "\\\\")
      suspicious!(:paths, entry, "The filename #{quote(entry)} is a network (UNC) path. Unpacking it on Windows could write " \
        "to a server chosen by the attacker, and send that server the credentials of the current user.")
    elsif name.start_with?("/", "\\")
      suspicious!(:paths, entry, "The filename #{quote(entry)} is an absolute path. Unpacking it could write anywhere on " \
        "the filesystem instead of the destination directory (\"Zip Slip\").")
    elsif name.match?(DRIVE_LETTER)
      suspicious!(:paths, entry, "The filename #{quote(entry)} starts with a drive letter. Unpacking it on Windows could write " \
        "to that drive instead of the destination directory (\"Zip Slip\").")
    elsif name.match?(HOME_DIRECTORY)
      suspicious!(:paths, entry, "The filename #{quote(entry)} starts with a reference to a home directory. `File.expand_path` " \
        "and shells replace it with an absolute path even when a destination directory is given, so unpacking it could overwrite " \
        "files such as \"~/.ssh/authorized_keys\".")
    elsif name.include?("\\")
      suspicious!(:paths, entry, "The filename #{quote(entry)} contains a backslash. It is a directory separator on Windows but " \
        "a normal character elsewhere, which can hide a path traversal (\"..\\\\..\\\\\") from checks that only look for \"/\". " \
        "The ZIP specification only permits forward slashes.")
    end
  end

  def check_components(entry, name)
    if name.include?("//")
      suspicious!(:paths, entry, "The filename #{quote(entry)} has an empty path component. The same file can be " \
        "spelled in several ways like this, which defeats checks for duplicate and forbidden paths.")
    end

    component = name[DOT_COMPONENT, 1]
    case component
    when nil
      nil
    when ".."
      suspicious!(:paths, entry, "The filename #{quote(entry)} has a \"..\" path component (path traversal). Unpacking it could " \
        "write outside of the destination directory and overwrite configuration, code or keys (\"Zip Slip\").")
    when "."
      suspicious!(:paths, entry, "The filename #{quote(entry)} has a \".\" path component. The same file can be " \
        "spelled in several ways like this, which defeats checks for duplicate and forbidden paths.")
    else
      suspicious!(:paths, entry, "The filename #{quote(entry)} has the path component #{component.byteslice(0, MAX_QUOTED_BYTES).inspect}. " \
        "Windows drops trailing dots and spaces, so this can become \"..\" after the path has been checked, and lead to a path traversal.")
    end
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

  def check_symlink(entry)
    return unless unix_mode(entry) & TYPE_MASK == TYPE_SYMLINK

    suspicious!(:symlinks, entry, "The entry #{quote(entry)} is a symbolic link. A link can point outside of the destination " \
      "directory, and a later entry can then be written _through_ it: if \"link\" points to \"/etc\", unpacking \"link/passwd\" " \
      "overwrites \"/etc/passwd\" even though neither filename looks dangerous. A link can also expose a private file to " \
      "whoever gets to read the unpacked files.")
  end

  def check_permissions(entry)
    mode = unix_mode(entry)
    type = mode & TYPE_MASK

    if (description = SPECIAL_TYPES[type])
      suspicious!(:permissions, entry, "The entry #{quote(entry)} is #{description} and not a file or a directory. Unpacked with " \
        "sufficient privileges, a device gives direct access to disks or memory, and reading from a pipe or a socket can block forever.")
    end

    bits = SPECIAL_BITS.select { |bit, _name| mode & bit == bit }.values
    if bits.any?
      suspicious!(:permissions, entry, "The entry #{quote(entry)} has the #{bits.join(", ")} permission #{bits.one? ? "bit" : "bits"} " \
        "set (mode #{"%04o" % (mode & 0o7777)}). An executable unpacked with setuid or setgid runs with the privileges of its owner or " \
        "group instead of those of the user who starts it, which permits privilege escalation. The sticky bit changes who can delete " \
        "files from a directory. An archive has no business setting any of these.")
    end
  end

  # We go by the filename
  def compare_type_with_filename(entry)
    type = unix_mode(entry) & TYPE_MASK
    named_as_directory = directory?(entry)
    if type == TYPE_DIRECTORY && !named_as_directory
      @report.add(:entry_type_mismatch, entry) { "The entry #{quote(entry)} is a directory according to its attributes, but its filename has no trailing slash" }
    elsif type == TYPE_FILE && named_as_directory
      @report.add(:entry_type_mismatch, entry) { "The entry #{quote(entry)} is a file according to its attributes, but its filename has a trailing slash" }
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

  # The upper half of the attributes is only defined to be the Unix mode for Unix-like hosts. But there are
  # archivers which say they are on DOS and store it regardless (p7zip did), and there are programs which use it
  # without looking at the host. So for the other hosts we believe the mode if it has a valid file type.
  def unix_mode(entry)
    mode = entry.external_attrs.to_i >> 16
    host = entry.made_by.to_i >> 8
    return mode if UNIX_HOSTS.include?(host) || KNOWN_TYPES.include?(mode & TYPE_MASK)
    0
  end

  def suspicious!(check, entry, message)
    raise ZipKit::FileReader::SuspiciousArchive.new(message, check: check, entry: entry)
  end

  # `inspect` leaves the text direction controls as they are, and they would then garble our message
  def quote(entry)
    name = entry.filename.byteslice(0, MAX_QUOTED_BYTES)
    name.force_encoding(utf8_flag?(entry) ? Encoding::UTF_8 : Encoding::BINARY)
    quoted = name.inspect.gsub(INVISIBLE_CHARACTERS) { |character| "\\u%04X" % character.ord }
    return quoted if entry.filename.bytesize <= MAX_QUOTED_BYTES
    "#{quoted}... (#{entry.filename.bytesize} bytes)"
  end
end
