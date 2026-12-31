## Unreleased

## 6.7.0

* Make `read_zip_structure` read archives with something appended to them (like padding, or a multipart boundary), with a wrong comment size, or with the last 1 or 2 bytes missing. It used to raise `MissingEOCD`. The end of central directory record has to be within the last 64 KB, lead to an actual central directory and be the last one, so several archives glued together still raise. The archive gets a `FileReader::Anomaly::EOCDCommentSizeMismatch` recorded, use `SanityCheck.default.raise_on(:eocd_comment_size_mismatch)` to refuse those.
* Do not read the entire Zip64 end of central directory record, only the fields we use. The size of the record comes from the archive, and a crafted one could make `FileReader` read almost all of the archive into memory.
* Record a `FileReader::Anomaly::HiddenCentralDirectory` if an archive says it is empty, but has another end of central directory record in the last 64 KB before that one which leads to files. Appending an empty record used to make all of the files disappear without any anomalies. You still get an empty archive, use `SanityCheck.default.raise_on(:hidden_central_directory)` to refuse those.
* Read an archive which declares 0 entries as an empty one even if it does have a central directory, instead of raising because of `:planted_central_directory`. It gets an `:excess_central_directory_entries` anomaly recorded.

## 6.6.0

* Make `FileReader` refuse archives which were crafted to derail it, or the code which extracts the files. `read_zip_structure` and `read_zip_straight_ahead` now raise `FileReader::SuspiciousArchive` (a subclass of `InvalidStructure`, and thus of `ReadError`) with an explanation of the suspected exploit. They detect overlapping and repeated entries, entries which refer to the central directory, spoofed sizes and entry counts, extreme compression ratios, planted central directories, path traversal (also when it is URL-encoded, uses lookalike characters or goes through a symlink) and other unsafe filenames, filenames in an unknown encoding and colliding paths (also the ones which only collide on macOS and Windows, like `Readme` and `README`). **All of the checks are on by default, and will refuse some archives which were readable before** - most notably those with filenames in legacy encodings. Use the `validate:` option to change what happens: `:raise` is the default, `:record` only records what it finds, and `:VERY_DANGEROUSLY_IGNORE` skips all of the checks. To choose per anomaly or to adjust the limits, give it a `FileReader::SanityCheck` such as `SanityCheck.default.record(:unknown_filename_encoding).raise_on(:too_many_entries, limit: 10_000)`. There is no limit on the total uncompressed size unless you set one with `raise_on(:excessive_uncompressed_size, limit: bytes)`.
* **Breaking:** `read_zip_structure`, `read_zip_straight_ahead` and `RemoteUncap.files_within_zip_at` return a `FileReader::Archive` instead of an Array. It is Enumerable, supports `[]`, `last`, `length`, `size`, `empty?` and destructuring, and gives you the actual Array with `entries` - so most code should not notice. Methods which change an Array, like `shift`, are not available: use `to_a` to get a copy.
* Add `FileReader::Archive#anomalies` with everything which is odd about an archive but does not affect reading it with `FileReader`, like a local header with a different filename than the central directory. The reader you get from `ZipEntry#extractor_from` has `anomalies` for the data of the entry. Every kind of anomaly is a subclass of `FileReader::Anomaly`. `SuspiciousArchive#anomaly` returns the anomaly which made the reader raise.
* Report a `FileReader::Anomaly::IncompleteRecovery` when `read_zip_straight_ahead` stops before the end of the archive, for example at an entry left behind by `Streamer#rollback!`. It used to return the entries up to that point without telling that there may be more.
* Add `symlink?`, `directory?`, `file?`, `special_file?` (devices, named pipes and sockets), `special_permissions?` (setuid, setgid and sticky bits) and `unix_permissions` to `FileReader::ZipEntry`, so that you can decide which entries to extract. To refuse archives with symlinks altogether use `SanityCheck.default.raise_on(:symlink)`.
* Add `ZipEntry#symlink_target_from` to read where a symlink points to, and `FileReader::SymlinkResolver` to find out where it _leads_ after following all the other symlinks in the archive. It raises `FileReader::UnsafeSymlink` if that is not a file or a directory in the same archive.
* Fix `FileReader` using the end of central directory record of an archive which is stored inside of the archive being read, if its comment size happened to reach the end of the outer archive.
* Make the reader returned by `ZipEntry#extractor_from` raise `FileReader::SuspiciousArchive` if a deflated entry inflates to less than its declared uncompressed size.
* Limit how much a single `extract(n_bytes)` returns for a deflated entry to about 16 MB (or about `n_bytes`, if that is more). A megabyte of compressed data can inflate to a gigabyte, all of which used to end up in one String. The next `extract` picks up where the last one left off, so a loop until `eof?` works like before - but a single call with a large `n_bytes` may no longer return everything. Use `extract` without an argument for that.
* The messages of `FileReader` errors and anomalies are always valid UTF-8 on a single line. Bytes in a filename which are not valid UTF-8 get replaced with U+FFFD, and control characters get escaped. The filename is still in there, so if your filenames are confidential use `SuspiciousArchive#kind` in your logs.
* Add `FileReader::Error` as the superclass of everything `FileReader` raises because of what is in an archive. `MissingEOCD`, `UnsupportedFeature` and `LocalHeaderPending` are not a `ReadError`, so before you had to list all of them.
* Make it possible to refuse archives with encrypted entries, or entries which use a compression method we do not support, before extracting anything - use `SanityCheck.default.raise_on(:unsupported_entry)`. By default they only get recorded. `ZipEntry#unsupported_feature` tells why an entry can't be extracted.
* Make it possible to read the other entries if the local header of one is damaged, using `SanityCheck.default.record(:unreadable_local_header)`.
* Raise `FileReader::SuspiciousArchive` instead of its superclass `InvalidStructure` if a deflated entry inflates to more than its declared uncompressed size, and permit to extract it regardless with `SanityCheck.default.record(:uncompressed_size_mismatch)`.
* Verify the CRC32 of the data when extracting with `ZipEntry#extractor_from`, and raise `FileReader::SuspiciousArchive` at the end of the entry if it does not match. Turn it off with `SanityCheck.default.ignore(:checksum_mismatch)`.
* Limit the size of the central directory `FileReader` is willing to read into memory to 128 MB. Adjust it with `SanityCheck.default.raise_on(:oversized_central_directory, limit: bytes)`.
* Raise `FileReader::InvalidStructure` when the deflated data of an entry is damaged, instead of letting a `Zlib::DataError` through. The original exception is available from `cause`.
* Raise `FileReader::UnsupportedFeature` from `ZipEntry#extractor_from` for encrypted entries, instead of returning the encrypted data or failing to inflate it.
* Raise `FileReader::InvalidStructure` when the data of an entry ends prematurely, after returning everything there was. For stored entries `extract` used to return `nil` while `eof?` stays `false`, which made the documented `extract(...) until reader.eof?` loop run forever. For deflated ones it is `Zlib::BufError` in 6.5.1, and the last of the data is lost.
* Make `auto_rename_duplicate_filenames: true` ignore case and Unicode normalization. After `README.txt` a `readme.txt` now becomes `readme (1).txt`, as otherwise one would overwrite the other when unpacked on macOS or Windows. Without automatic renaming nothing changes.
* Make `Streamer.new(ocf: true)` work outside of the main Ractor. It raised a `Ractor::IsolationError` for every filename there, since `String#unicode_normalize` only works in the main Ractor.

## 6.5.1

* Make `FileReader` extract highly compressible deflated entries in full. The reader stopped once it had read all of the compressed data, but zlib can still have output pending at that point - so the last part of the entry went missing and `extract` returned `nil` without `eof?` ever becoming `true`. For an entry of 16500 zero bytes that was all of it. Nothing was raised, so if you have extracted such entries by calling `extract` until it returns `nil`, compare the size of what you have got with `uncompressed_size`. (#50)
* Raise `Zlib::BufError` when extracting a deflated entry whose data is cut short. `extract` returned `nil` before while `eof?` stayed `false`, so depending on how you wrote the loop you would get a shorter file or never leave the loop. Damaged data already raises a `Zlib::Error`, so if you rescue that you are covered. (#50)

## 6.5.0

* Give `PathSet::Conflict` (and so `PathSet::FileClobbersDirectory` and `PathSet::DirectoryClobbersFile`) the `path` and `conflicting_path` readers. `path` is the path which was being added, and `conflicting_path` is the path already in the archive it collides with. They differ when the conflict is with one of the directories the new path goes into: after adding the file `about`, adding `about/index.html` raises `DirectoryClobbersFile` with `path` of `"about/index.html"` and `conflicting_path` of `"about"`, so you no longer need to keep your own list of paths to tell which entry is at fault. The messages are now one line naming both paths, like `"about" is already a file in the archive, so "about/index.html" cannot be placed inside it`. If you match on the old message text, match on the class and the readers instead. `Conflict.new(message)` still works. (#47)
* Stop `FileReader` raising `FileReader::ReadError` on an extra field which ends in alignment padding. Extra fields are a sequence of records - a 2-byte header ID, a 2-byte payload size and that many bytes of payload - but writers which align entries pad the extra field with zero bytes (Android's `zipalign` did, before the tagged `0xD935` alignment extra field), and a remainder of 1 to 3 bytes is too short to parse as a record. The reader now stops parsing at the first thing which cannot be a well-formed record, the way Go's `archive/zip`, Python's `zipfile` and Info-ZIP's `unzip` do. That also covers a record whose declared payload size runs past the end of the extra field, which raised before. Records with header ID 0 are padding as well, since that ID is not assigned to anything, and no longer end up in the parsed extra field table. (#46)

## 6.4.3

* Move the test suite from RSpec to minitest and run it in parallel, in one forked process per CPU core. Run it with `bundle exec rake test` (it was `rake spec`), and see CONTRIBUTING.md for `TEST_WORKERS` and `SEED`. The `rspec`, `rspec-mocks` and `complexity_assert` development dependencies are gone. Nothing changes for users of the library.
* Make `FileReader.read_zip_structure` check the offset and size of the Zip64 end of central directory record against the position of the Zip64 EOCD locator, and raise `FileReader::InvalidStructure` if the record does not fit in front of it. The 8-byte record size went straight into `IO#read`, and `File#read` allocates the requested length upfront - so a crafted archive made reading it raise `NoMemoryError`, which `rescue => e` does not catch. Over `RemoteIO` it fetched the rest of the object instead. (#41)
* Raise `FileReader::ReadError` instead of `RangeError` when an offset in the archive is too large to seek to, like a Zip64 local header offset of `2**64 - 1`. (#42)
* Raise `FileReader::MissingEOCD` when `FileReader.read_zip_structure` is given an empty IO. It raised a `NoMethodError` (`undefined method 'bytesize' for nil`) before, which callers could not rescue as a ZIP error. (#38)
* Make `FileReader.read_zip_structure` read at most the declared central directory size (plus 64KB of allowance for archives which misreport it), instead of everything from the start of the central directory to the end of the IO. An archive with data stuffed in front of the EOCD made the reader load all of it into one String - over `RemoteIO`, download all of it. A central directory offset past the EOCD now raises `FileReader::InvalidStructure`. (#39)
* Make the reader returned by `ZipEntry#extractor_from` raise `FileReader::InvalidStructure` once a deflated entry inflates to more than its declared uncompressed size, instead of returning whatever the deflate stream produces. Inflation now happens in 16KB pieces, so a single `extract` call no longer inflates a small chunk of input into many megabytes before returning. (#40)

## 6.4.2

* Write every ZIP record with a single `Array#pack` and a single `<<` to the destination, instead of one per field. Archives with lots of entries get written about 1.5x faster.
* Unpack the fixed fields of local and central directory headers in one go in `FileReader`, and read 4KB upfront for a local file header instead of the maximum possible 128KB. `FileReader.read_zip_structure` with local headers gets about 5x faster on archives with many entries, and parsing the central directory alone about 2x.
* Fix `ZipWriter` converting the given `mtime` to UTC in place. The local file header got the DOS time in local time and the central directory header got it in UTC, and the caller was left with a Time object in UTC.
* Remove the `C_CHAR` and `C_INT4` constants from `ZipWriter`, which were never meant to be public (the other packspec constants were private already).
* Add `"cache-control" => "no-transform"` to `OutputEnumerator.streaming_http_headers`, and add `no-transform` to the `Cache-Control` of the response in `zip_kit_stream` (keeping whatever the controller has set there). `Rack::Deflater` only leaves a response alone if it has `no-transform` or a content encoding other than `identity`, so the `content-encoding: identity` we were sending did not stop it - it gzipped the ZIP all the same, and with `sync: false` buffered all of it to do so. If you replace our `cache-control` with your own, keep `no-transform` in it.

## 6.4.1

* Use lowercase names for the HTTP headers ZipKit produces, since Rack 3 requires them (`Rack::Lint` rejects uppercase header names). `OutputEnumerator.streaming_http_headers` now returns `"content-type"`, `"last-modified"`, `"content-encoding"` and `"x-accel-buffering"`. This is a breaking change if you look those headers up or override them in the returned Hash using the capitalised names: `headers["Content-Type"]` is now `nil`, and `headers["Content-Type"] = "application/epub+zip"` adds a second content type instead of replacing ours. Use the lowercase names instead. `zip_kit_stream` in Rails is not affected: it now merges our headers into the response regardless of case, so headers Rails sets itself (like the content type) still take precedence and do not get sent twice.

## 6.4.0

* Add `Streamer.new(io, ocf: true)` for writing EPUB (OCF) and OpenDocument containers. The first entry must then be a stored `mimetype` file with its sizes in the local header, and `Streamer::OCFViolation` is raised otherwise. That entry is written without the extended timestamp extra field, which those formats forbid - before, they could not be produced with ZipKit at all. File names get checked against the OCF rules as well: valid UTF-8, no forbidden characters, segments of at most 255 bytes not ending with a `.`, and no two names in a directory which only differ by case or Unicode normalization.
* Add `Streamer#write_mimetype_file` and `SizeEstimator#add_mimetype_entry`
* Add the `extended_timestamp:` keyword argument to `ZipWriter#write_local_file_header` and `ZipWriter#write_central_directory_file_header`

## 6.3.6

* Fix the end of central directory record counting entries discarded by `rollback!`, which made archives with a rolled back entry unreadable for readers which check the entry count (including `ZipKit::FileReader`).
* Make ZipKit usable from within Ractors: freeze the computed String constants in `ZipWriter`, `BlockDeflate` and `RackChunkedBody`, and stop defining the raising `BlockWrite` methods with `define_method`. Ractor tests run on Ruby 4.0 in CI.

## 6.3.5

* Make `WriteBuffer#<<` much faster for lots of tiny writes, like the XML fragments written by libraries such as caxlsx. Strings are no longer copied with `String#b` before being appended: on Ruby 3.4+ `String#append_as_bytes` is used, on older Rubies the string is converted only if Ruby refuses to append it. Mixing binary strings and non-ASCII strings still works, and the writable still always receives binary strings.
* `WriteBuffer` now flushes before a write would make the buffer exceed its size (instead of after), so that it never outputs chunks larger than the buffer size, and writes which are larger than the buffer size are still passed through without getting copied.
* `WriteBuffer` no longer preallocates (and immediately discards) a zero-filled String of twice its buffer size, which makes writing ZIPs with lots of small files faster.
* Require `stringio` in `ZipWriter`, which uses it. Previously writing a ZIP could fail with a `NameError` if nothing else in the process had loaded `stringio`.
* Add `bench/write_buffer_bench.rb`

## 6.3.4

* Fix a bug whereby `rollback!` would cause an exception without any entries having been written yet (rollback on first entry).

## 6.3.3

* Make sure `Writable#<<` converts the strings it is given into binary if they are not already in binary. This fixes an issue where `Heuristic` would suddenly start forwarding strings as-is to downstream callees. There is a lot of spots where the string-to-write gets forwarded and converting in every single one will be quite wasteful, but it can be handy to do in a few key places.
* Make sure `WritableBuffer#<<` converts the strings it is given into binary if they are not already in binary. This helps prevent an issue where the receiving object the buffer flushes to is in a different encoding than binary (and all of our use cases assume bytes anyway, except for filenames).
* When rescuing a failed `write_file`, differentiate between `#close`
  and `#release_resources_on_failure!`. Closing a Writable can still try
  to do things to the Streamer output, it can try to write to the destination
  IO which is no longer accepting writes and so on. What we do want is to
  safely destroy the zlib deflaters.

## 6.3.2

* Make sure `rollback!` correctly works with `write_file` and the original exception gets re-raised from `write_file` if
  closing the current entry happens in `Writable#close`

## 6.3.1

* Include `RailsStreaming` in a Rails loader callback, so that ActionController does not need to be in the namespace.

## 6.3.0

* Include `RailsStreaming` automatically via a Railtie. It is not really necessary to force people to manage it manually.

## 6.2.2

* Make sure "zlib" gets required at the top, as it is used everywhere
* Improve documentation
* Make sure `zip_kit_stream` honors the custom `Content-Type` parameter
* Add a streaming example with Sinatra (and add a Sinatra app to the test harness)

## 6.2.1

* Make `RailsStreaming` compatible with `ActionController::Live` (previously the response would hang)
* Make `BlockWrite` respond to `write` in addition to `<<`

## 6.2.0

* Remove forced `Transfer-Encoding: chunked` and the chunking body wrapper. It is actually a good idea to trust the app webserver to apply the transfer encoding as is appropriate. For the case when "you really have to", add a bypass in `RailsStreaming#zip_kit_stream` for forcing the chunking manually.

## 6.1.0

* Add Sorbet `.rbi` for type hints and resolution. This should make developing with zip_kit more pleasant, and the library - more discoverable.

## 6.0.1

* Fix `require` for the `VERSION` constant, as Zeitwerk would try to resolve it in Rails context, bringing the entire module under its reloading.

## 6.0

* Remove `RackBody` because it is just `OutputEnumerator`. Add a convenience method for Rack response generation.
* Rebirth as zip_kit
* Adopt MIT license. The changes from 5.x get grandfathered in. The base for the fork is the 4.x version which was still MIT-licensed.
* Bump minimum Ruby version to 2.6
* Respond to `#write` in all objects that respond to `#<<`, because they should be usable with `IO.copy_stream`
* Allow the last file to be suppressed in the central directory via Streamer#rollback!
* Allow heuristic compression. Use `Streamer#write_file` to let zip_kit pick the right compression method for you. If a file will benefit from
  compression, it is going to be written deflated. If it will not - it will be written stored. Evaluation is based on the first 128KB of the file contents.
* Make RackBody future-proof for Rack 3.x by adding a chunked body encoder
* Fix Rails buffering the response unexpectedly, which could happen due to either of wrong content encoding, HTTP/1.0 protocol being requested or the Rack::ETag
* Allow objects that only respond to `#write` as streaming destination. The Rails `stream` object in ActionController::Live is like that.
* Fix uses of `Time.now` in tests for Ruby 3 compatibility

# zip_tricks version history

## 5.6.0

* Add customisable `unix_permissions` to Streamer and ZipWriter. Beware that customising these permissions can lead to the archive failing to expand with some unarchiving applications, and is especially sensitive for directories.

## 5.5.0

* In `OutputEnumerator` apply some amount of buffering to be within a UNIX socket size for metatada writes. This
  speeds up usage with Puma by about 20 percent, as there won't be as many `syswrite` calls on the socket.
* Make `StoredWriter` and `DeflatedWriter` public constants so that standalone tests can be written for them

## 5.4.0

* Use block form for zlib Deflater calls to conserve memory
* Do not change string encoding in writer wrappers (avoid extra work)
* Fix a zlib deflater object being leaked per archived file
* Speed up streaming CRC32 computation
* When running tests, assign the port for the Puma server dynamically
* Reduce string allocations in the block deflate spec
* Make sure RemoteUncap specs run under JRuby correctly
* Replace Rails::Live streaming with iterable body streaming to avoid issues with Rails::Live across the board
* Remove `qa/` directory and scripts, as the tests for the library proper should now be sufficient
* Fix some documentation and sample code omissions and inconsistencies.

## 5.3.1

* Fix extended timestamp timestamp value encoding. Previously we would use an incorrect encoding for the timestamp value, which would output correct but nonsensical timestamps. The pack specifier is now changed to output the correct value.

## 5.3.0

* Raise in `Streamer#close` when the IO offset of the Streamer does not match the size of the written entries. This is a situation which
  can occur if one adds the local headers, writes the bodies of the files to the socket/output directly, and forgets to adjust the internal
  Streamer offset. The unadjusted offset would then produce incorrect values in both the local headers which come after the missing
  offset adjustment _and_ in the central directory headers. Some ZIP unarchivers are able to recover from this (ones that read
  files "straight-ahead" but others aren't - if the ZIP unarchiver uses central directory entries it would be using incorrect offsets.
  Instead of producing an invalid ZIP, raise an exception which explains what happened and how it can be resolved.

## 5.2.0

* Remove `Streamer#add_compressed_entry` and `SizeEstimator#add_compressed_entry`

## 5.1.1

* Fix extended timestamp extra field output. The first bit of the flag would be set instead of the last bit of
  the flag, which made it impossible for Rubyzip to read the timestamp of the entry - and it would also make
  the extra field useless for most reading applications.

## 5.1.0

* Slightly rework `RemoteIO` and `RemoteUncap` and make sure they work correctly by spinning up a test webserver
  to verify their operation. The changes to the documented API are fairly small so this is still marked as a minor
  release.

## 5.0.0

* Disable automatic filename deduplication by default, because it does not play nice with file/directory
  clobbering. The option can still be enabled by passing `auto_rename_duplicate_filenames: true` to the Streamer
  and all modules that use it
* Adopt [Hippocratic license v. 1.2](https://firstdonoharm.dev/version/1/2/license.html)
  Note that this might make the license conditions unacceptable for your project. If that is the case,
  you can use the 4.x branch of the library which stays under the original, exact MIT license.

## 4.8.0

* Make sure that when directories clobber files and vice versa we raise a clear error. Add `PathSet` which keeps track of entries
  and all the directories needed to create them, document `PathSet`
* Move the `uniquify_filenames` function into a module for easier removal later
* Add the `auto_rename_duplicate_filenames` parameter to `Streamer` constructor. We need to make this optional
  because making filenames unique can be very tricky when subdirectories are involved, and strictly
  speaking we should not be applying this transformation at all - there should be no output of
  duplicate filenames by the caller. So making the filenames should be available, but optional.

## 4.7.4

* Use a single fixed capacity string in `StreamCRC32.from_io` to avoid unnecessary allocations
* Fix a few tests that were calling out to external binaries

## 4.7.3

* Fix `RemoteUncap#request_object_size` to function correctly

## 4.7.2

* Relax bundler dependency so that both bundler 1.x and 2.x are supported cleanly

## 4.7.1

* Bump rubyzip to 1.2.2 to mitigate CVE-2018-1000544

## 4.7.0

* Replace `RackBody` with `OutputEnumerator` since we want to provide a generic way of deferring ZIP output, also when using enumerators.
* Remove `RackBody#close` since we got nothing to close 🤷‍♂️
* Hint nginx that response buffering should be disabled when using Rails zip streaming

## 4.6.0

* Add `mtime:` option to all Streamer methods for adding files and directories, to permit setting modification time per-entry
* Optimize EOCD signature lookup when reading archives
* Reformat using the [we_transfer_style](https://rubygems.org/gems/we_transfer_style) Rubocop rules and conventions
* Add code of conduct and contribution guidelines
* Reduce the size of the CRC32 buffer to 64KB (backed by a benchmark), extract buffering into a wrapper proxy

## 4.5.2

* Replace the incorrectly used `file` type for empty directory entries with the appropriate `directory` type

## 4.5.1

* Speed up CRC32 calculation using a buffer of 5MB (have to combine CRCs less often)

## 4.5.0

* Rename `Streamer#add_compressed_entry` and `SizeEstimator#add_compressed_entry` to `add_deflated_entry`
  to indicate the type of compression that is going to get used.
* Make  `Streamer#write_(deflated|stored)_file` return a writable object that can be `.close`d, to
  permit usage of those methods in situations where suspending a block is inconvenient (make deferred writing possible).
* Fix CRC32 checksums in `Streamer#write_deflated_file`
* Add `Streamer#update_last_entry_and_write_data_descriptor` to permit externally-driven flows that use data descriptors

## 4.4.2

* Add 2.4 to Travis rubies
* Fix a severe performance degradation in Streamer with large file counts (https://github.com/WeTransfer/zip_tricks/pull/14)

## 4.4.1

* Tweak documentation a little

## 4.4.0

* Add `Streamer#add_empty_directory_entry` for writing empty directories/folders into the ZIP

## 4.3.0

* Add a native Rails streaming module for easier integration of ZipKit into Rails controllers

## 4.2.4

* Get rid of Jeweler in favor of the standard Bundler/rubygems gem tasks

## 4.2.3

* Instead of BlockWrite, use intrim flushes of the same zlib Deflater

## 4.2.2

* Rewrite small data writes to perform less calls to `pack`

## 4.2.1

* Uniquify filenames during writes, so that the caller doesn't have to.

## 4.2.0

* Make it possible to swap the destination for Streamer writes, to improve `Range` support in the
  download server. Sometimes it might be useful to actually "redirect" the output to a different IO
  or buffer, without having to provide our own implementation of this switching.

## 4.1.0

* Implement brute-force straight-ahead reading of local file headers, for damaged or
  incomplete ZIP files

## 4.0.0

* Make reading local headers optional, since we need it but we don't have to use it for all archives. Ideally
  we should only do it when a reasonable central directory cannot be found. This can also happen under normal
  usage, when we are dealing with a ZIP-within-a-ZIP or when the end of the ZIP file has been truncated on
  write.
* Make sure `Writable#write` returns the number of bytes written (fix `IO.copy_stream` compatibility)

## 3.1.1

* Fix reading Zip64 extra fields. Only read fields that have corresponding "normal" fields set to overflow value.

## 3.1.0

* Fix `FileReader` failing where the EOCD marker would be detected multiple times at the end of a ZIP, which
  is something that _can_ happen during normal usage - a byte pattern has to appear twice to trigger the bug.
* Add support for archive comment customization

## 2.8.1

* Fix the bug with older versions of The Unarchiver refusing to open our Zip64 files

## 2.8.0

* Replace RubyZip with a clean-room ZIP writer, due to the overly elaborate Java-esque structure of RubyZip being hostile
  to modifications. The straw that broke the camel's back in this case is the insistence of RubyZip on writing out padding
  for the Zip64 extra fields in the local entries that it would never replace with useful data, which was breaking unarchiving
  when using Windows Explorer.

## 2.7.0

* Add `Streamer#write` so that the Streamer can be used as argument to `IO.copy_stream`

## 2.6.1

* Fi 0-byte reads in RemoteIO of RemoteUncap

## 2.6.0

* Set up open-source facilities (Github, Travis CI...)
* Add RemoteUncap for listing ZIP archives located on HTTP servers without having to download them.
  RemoteUncap downloads the central directory only using HTTP `Range` headers.

## 2.5.0

* Add Manifest for building a map of the ZIP file (for later Range support)

## 2.4.3  (Internal rel)

* Extract [very_tiny_state_machine](https://rubygems.org/gems/very_tiny_state_machine) gem from ZipKit

## 2.4.1  (Internal rel)

* Include StreamCRC32 in the README

## 2.3.1  (Internal rel)

* Restore a streaming CRC facility

## 2.2.1  (Internal rel)

* Ensure WriteAndTell plays nice with strings in other encodings than BINARY

## 2.2.0  (Internal rel)

* Fix bytes_written return from deflate_in_blocks
* Raise on invalid Streamer IO arguments
* Set the EFS flag for UTF-8 filenames
* Add a RackBody object for plugging ZipKit into Rack
* Add an offset wrapper for IOs given to Streamer, to support size estimation
* Ensure the given compression level is supported

## 2.0.0 (Internal rel)

* Implements streaming zip based on RubyZip
