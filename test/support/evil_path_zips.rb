# frozen_string_literal: true

# Builds the archives in test/zip_kit/evil_zips/paths. The archives are well-formed, only the
# filenames and the attributes of the entries are hostile. To rebuild them, run
#
#     bundle exec ruby test/support/evil_path_zips.rb

require "stringio"
require "zlib"
require_relative "../../lib/zip_kit"

module EvilPathZips
  DIRECTORY = File.expand_path("../zip_kit/evil_zips/paths", __dir__)

  UNIX = 3
  DOS = 0
  UTF8 = 0x0800

  # Filename (without extension) => the check which has to catch it, and the entries of the archive
  ARCHIVES = {
    "empty_name" => [:unsafe_filename, [{filename: ""}]],
    "traversal" => [:path_traversal, [{filename: "../../../../tmp/evil.txt"}]],
    "traversal_nested" => [:path_traversal, [{filename: "docs/../../evil.txt"}]],
    "traversal_at_end" => [:path_traversal, [{filename: "docs/.."}]],
    "traversal_trailing_space" => [:path_traversal, [{filename: ".. /.. /evil.txt"}]],
    "traversal_backslash" => [:path_traversal, [{filename: "..\\..\\evil.txt"}]],
    "traversal_percent_encoded" => [:path_traversal, [{filename: "docs/%2e%2e/%252E%252e%2fevil.txt"}]],
    "traversal_fullwidth" => [:path_traversal, [{filename: "docs/\uFF0E\uFF0E\uFF0F\u2025/evil.txt", gp_flags: UTF8}]],
    "traversal_overlong_utf8" => [:unknown_filename_encoding, [{filename: "..\xC0\xAFevil.txt", gp_flags: UTF8}]],
    "traversal_lookalike_slash" => [:path_traversal, [{filename: "..\u2215evil.txt", gp_flags: UTF8}]],
    "combining_characters" => [:unsafe_filename, [{filename: "a" + "\u0301\u0316" * 500, gp_flags: UTF8}]],
    "current_directory" => [:redundant_path_component, [{filename: "./evil.txt"}]],
    "empty_component" => [:redundant_path_component, [{filename: "docs//evil.txt"}]],
    "absolute" => [:path_traversal, [{filename: "/etc/cron.d/evil"}]],
    "home_directory" => [:path_traversal, [{filename: "~/.ssh/authorized_keys"}]],
    "home_directory_itself" => [:path_traversal, [{filename: "~root"}]],
    "drive_letter" => [:path_traversal, [{filename: "C:/Windows/evil.dll"}]],
    "unc" => [:path_traversal, [{filename: "\\\\attacker.example\\share\\evil.dll"}]],
    "nul_byte" => [:unsafe_filename, [{filename: "shell.php\0.jpg"}]],
    "terminal_escape" => [:unsafe_filename, [{filename: "\e[2Jreadme.txt"}]],
    "newline" => [:unsafe_filename, [{filename: "readme.txt\nforged log line"}]],
    "c1_control" => [:unsafe_filename, [{filename: "read\u009B2Jme.txt", gp_flags: UTF8}]],
    "bidi_override" => [:unsafe_filename, [{filename: "invoice\u202Efdp.exe", gp_flags: UTF8}]],
    "unflagged_cp437" => [:unknown_filename_encoding, [{filename: "r\x82sum\x82.txt"}]],
    "invalid_utf8" => [:unknown_filename_encoding, [{filename: "r\xE9sum\xE9.txt", gp_flags: UTF8}]],
    "same_file_twice" => [:conflicting_paths, [{filename: "a.txt", body: "harmless"}, {filename: "b.txt"}, {filename: "a.txt", body: "evil"}]],
    "file_as_directory" => [:conflicting_paths, [{filename: "a"}, {filename: "a-b"}, {filename: "a/b/evil.txt"}]],
    "file_and_directory" => [:conflicting_paths, [{filename: "a/", mode: 0o040755}, {filename: "a"}]],
    "casefold_same_file" => [:casefold_conflict, [{filename: "README.txt", body: "harmless"}, {filename: "Readme.txt"}]],
    "casefold_file_as_directory" => [:casefold_conflict, [{filename: "bin"}, {filename: "BIN/evil.txt"}]],
    "casefold_composition" => [:casefold_conflict, [{filename: "\u00E9.txt", gp_flags: UTF8, body: "harmless"}, {filename: "e\u0301.txt", gp_flags: UTF8}]],
    "symlink_write_through" => [:write_through_symlink, [{filename: "link", mode: 0o120777, body: "/tmp"}, {filename: "link/evil.txt"}]],
    "symlink_write_through_different_case" => [:write_through_symlink, [{filename: "link", mode: 0o120777, body: "/tmp"}, {filename: "LINK/evil.txt"}]]
  }.freeze

  # These get read, but the entry can be asked whether it is something special. Filename => the method which
  # has to return `true` for the last of the entries, and the entries of the archive
  SPECIAL_ENTRIES = {
    "symlink" => [:symlink?, [{filename: "link", mode: 0o120777, body: "/etc/passwd"}]],
    "symlink_traversal" => [:symlink?, [{filename: "docs/", mode: 0o040755}, {filename: "docs/link", mode: 0o120777, body: "../../evil.txt"}]],
    "symlink_escape_through_symlink" => [:symlink?, [
      {filename: "a", mode: 0o120777, body: "."}, {filename: "evil.txt"}, {filename: "link", mode: 0o120777, body: "a/../evil.txt"}
    ]],
    "symlink_circle" => [:symlink?, [{filename: "a", mode: 0o120777, body: "link"}, {filename: "link", mode: 0o120777, body: "a"}]],
    "symlink_dos_host" => [:symlink?, [{filename: "link", mode: 0o120777, body: "/etc/passwd", host: DOS}]],
    "setuid" => [:special_permissions?, [{filename: "sh", mode: 0o104755}]],
    "setgid" => [:special_permissions?, [{filename: "sh", mode: 0o102755}]],
    "sticky" => [:special_permissions?, [{filename: "shared/", mode: 0o041777}]],
    "setuid_without_type" => [:special_permissions?, [{filename: "sh", mode: 0o004755}]],
    "character_device" => [:special_file?, [{filename: "mem", mode: 0o020666}]],
    "block_device" => [:special_file?, [{filename: "sda", mode: 0o060666}]],
    "fifo" => [:special_file?, [{filename: "pipe", mode: 0o010644}]],
    "socket" => [:special_file?, [{filename: "sock", mode: 0o140644}]]
  }.freeze

  # Offsets of "version made by" and of the external attributes in a central directory file header
  MADE_BY_OFFSET = 4
  EXTERNAL_ATTRS_OFFSET = 38

  # @param entries[Array<Hash>] the `filename:` of every entry, and optionally its `mode:`, `gp_flags:`, `host:` and `body:`
  # @return [String] the bytes of the archive
  def self.build(entries)
    writer = ZipKit::ZipWriter.new
    out = StringIO.new("".b)
    central_directory = "".b

    entries.each do |entry|
      filename = entry.fetch(:filename).b
      default_body = filename.end_with?("/") ? "" : "evil"
      body = entry.fetch(:body, default_body).b
      attributes = {
        filename: filename,
        gp_flags: entry.fetch(:gp_flags, 0),
        storage_mode: 0,
        compressed_size: body.bytesize,
        uncompressed_size: body.bytesize,
        crc32: Zlib.crc32(body),
        mtime: Time.utc(2024, 1, 1)
      }
      header = StringIO.new("".b)
      writer.write_central_directory_file_header(io: header, local_file_header_location: out.pos, **attributes)
      header = header.string
      header[MADE_BY_OFFSET, 2] = [52, entry.fetch(:host, UNIX)].pack("CC")
      header[EXTERNAL_ATTRS_OFFSET, 4] = [entry.fetch(:mode, 0) << 16].pack("V")
      central_directory << header

      writer.write_local_file_header(io: out, **attributes)
      out << body
    end

    location = out.pos
    out << central_directory
    writer.write_end_of_central_directory(io: out, start_of_central_directory_location: location,
      central_directory_size: central_directory.bytesize, num_files_in_archive: entries.length, comment: "")
    out.string
  end

  def self.write_all
    ARCHIVES.merge(SPECIAL_ENTRIES).each do |name, (_expectation, entries)|
      File.binwrite(File.join(DIRECTORY, "#{name}.zip"), build(entries))
    end
  end
end

EvilPathZips.write_all if $PROGRAM_NAME == __FILE__
