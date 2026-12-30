# Generates the hostile archives in test/zip_kit/evil_zips. The archives are committed, so this only
# needs to run when you add or change one:
#
#    bundle exec ruby test/support/evil_zips.rb
#
# All of them are inert unless something unpacks them without any checks, and even then the
# largest one unpacks to about 200 MB.
require "zlib"
require "stringio"
require_relative "../../lib/zip_kit"

module EvilZips
  extend self

  DIRECTORY = File.expand_path("../zip_kit/evil_zips", __dir__)
  MTIME = Time.utc(2024, 1, 1)
  MEGABYTE = 1024 * 1024

  # `method` and the sizes are what the headers claim, regardless of the data
  Record = Struct.new(:name, :data, :crc32, :uncompressed_size, :compressed_size, :storage_mode, :offset, keyword_init: true) do
    def headers
      {filename: name, compressed_size: compressed_size, uncompressed_size: uncompressed_size, crc32: crc32,
       gp_flags: 0, storage_mode: storage_mode, mtime: MTIME, extended_timestamp: false}
    end
  end

  def generate_all
    fixtures = public_instance_methods(false) - [:generate_all]
    fixtures.each { |name| File.binwrite(File.join(DIRECTORY, "#{name}.zip"), public_send(name)) }
  end

  # ## Overlaps

  # 500 central directory entries, all of them using one local header
  def overlap_one_local_header_many_names
    kernel = deflated("a.bin", zeros(MEGABYTE))
    archive([kernel], cdir: 500.times.map { |i| kernel.dup.tap { |r| r.name = "%03d.bin" % i } })
  end

  # The same central directory entry over and over, name included
  def overlap_repeated_entry
    kernel = deflated("a.bin", zeros(MEGABYTE))
    archive([kernel], cdir: [kernel] * 500)
  end

  # The "quoted overlap" from https://www.bamsoftware.com/hacks/zipbomb/ - every file starts with a
  # non-final stored deflate block containing the local header of the next file, and then continues
  # into the data of that file. This is a completely valid ZIP and all the CRC32s are correct.
  def overlap_quoted_local_headers
    contents = zeros(MEGABYTE)
    records = [deflated("99.bin", contents)]
    98.downto(0) do |i|
      following = records.first
      header = local_header(following)
      contents = header + contents
      data = [0, header.bytesize, header.bytesize ^ 0xFFFF].pack("Cvv") + header + following.data
      records.unshift(Record.new(name: "%02d.bin" % i, data: data, crc32: Zlib.crc32(contents),
        uncompressed_size: contents.bytesize, compressed_size: data.bytesize, storage_mode: 8))
    end

    out = "".b
    records.each do |r|
      r.offset = out.bytesize
      # 5 bytes for the header of the stored deflate block
      out << local_header(r) << ((r == records.last) ? r.data : r.data.byteslice(0, 5))
    end
    finish(out, records)
  end

  # Same idea, but the local headers of the following files get quoted by the extra field - so
  # the compressed data of all the entries is at the same offset
  def overlap_quoted_by_extra_field
    kernel = deflated("9.bin", zeros(MEGABYTE))
    records = [kernel]
    tail = local_header(kernel)
    8.downto(0) do |i|
      record = kernel.dup.tap { |r| r.name = "#{i}.bin" }
      header = local_header(record)
      header[28, 2] = [tail.bytesize + 4].pack("v")
      tail = header + [0x9999, tail.bytesize].pack("vv") + tail
      records.unshift(record)
    end
    # Local headers are 30 + 5 bytes, with a 4 byte extra field record header in between
    records.each_with_index { |r, i| r.offset = i * 39 }
    finish(tail + kernel.data, records)
  end

  # The second entry sits inside the stored data of the first
  def overlap_entry_inside_stored_entry
    inner = stored("inner.txt", "I am inside")
    outer = stored("outer.txt", "before " + local_header(inner) + inner.data + " after")
    out = local_header(outer) + outer.data
    outer.offset = 0
    inner.offset = local_header(outer).bytesize + 7
    finish(out, [outer, inner])
  end

  # The local headers are far enough apart going by the central directory, and only the
  # filename length in the local header reveals that the data overlaps
  def overlap_only_visible_in_local_headers
    first = stored("a" * 100, "first")
    second = stored("b.txt", "second")
    header = local_header(first)
    # The second entry begins within the filename of the first
    second_entry = local_header(second) + second.data
    header[60, second_entry.bytesize] = second_entry
    first.name = header.byteslice(30, 100)
    first.offset = 0
    second.offset = 60
    finish(header + first.data, [first, second])
  end

  # ## Central directory used as something else

  # The local header of an entry is embedded in the name of another central directory entry
  def cdir_contains_local_header
    inner = stored("in.txt", "")
    first = stored("a.txt", "hello")
    carrier = stored(local_header(inner), "")
    out = place([first, carrier])
    # The filename follows the fixed fields of the second central directory entry
    inner.offset = out.bytesize + (46 + 5) + 46
    finish(out, [first, carrier, inner])
  end

  # The offset of the entry is the offset of its own central directory entry
  def cdir_entry_refers_to_itself
    record = stored("a.txt", "hello")
    out = place([record])
    record.offset = out.bytesize
    finish(out, [record])
  end

  # The compressed data continues through the central directory and the EOCD
  def cdir_inside_entry_data
    record = stored("a.txt", "hello")
    out = place([record])
    record.compressed_size = record.uncompressed_size = 80
    out[0, local_header(record).bytesize] = local_header(record)
    finish(out, [record])
  end

  # The EOCD points to the central directory of an archive which is stored inside of this one. The offset in
  # there is relative to the inner archive, but it does lead to a local header in the outer one
  def cdir_of_nested_archive
    inner = archive([stored("inner.txt", "I am in the inner archive")])
    outer = stored("inner.zip", inner)
    out = place([outer])
    inner_cdir_at = inner.index("PK\x01\x02".b)
    inner_cdir_size = inner.rindex("PK\x05\x06".b) - inner_cdir_at
    out + cdir_entry(outer) + eocd(entries: 1, size: inner_cdir_size, offset: 30 + 9 + inner_cdir_at)
  end

  # ## Sizes

  # Declares 100 bytes, inflates to a megabyte
  def size_understated
    archive([deflated("small.txt", zeros(MEGABYTE)).tap { |r| r.uncompressed_size = 100 }])
  end

  # Declares more than the data inflates to, while being possible for deflate
  def size_overstated
    archive([deflated("large.txt", "hello" * 10).tap { |r| r.uncompressed_size = 1000 }])
  end

  # Declares 4 GB for 10-something bytes of deflated data
  def size_impossible_for_deflate
    archive([deflated("huge.txt", "hello").tap { |r| r.uncompressed_size = 0xFFFFFFFE }])
  end

  # Same but an exabyte, by way of Zip64
  def size_impossible_for_deflate_zip64
    archive([deflated("huge.txt", "hello").tap { |r| r.uncompressed_size = 2**60 }])
  end

  def size_stored_mismatch
    archive([stored("a.txt", "hello").tap { |r| r.uncompressed_size = 5000 }])
  end

  # The deflate stream ends way before the compressed data does
  def size_data_hidden_after_deflate_stream
    record = deflated("a.txt", "hello")
    record.data += "I am never going to be unpacked"
    record.compressed_size = record.data.bytesize
    archive([record])
  end

  # The deflate stream never finishes. Makes a loop which waits for `eof?` run forever
  def size_deflate_stream_truncated
    record = deflated("a.txt", Random.new(1).bytes(1000))
    record.data = record.data.byteslice(0, 500)
    record.compressed_size = 500
    archive([record])
  end

  # ## Compression ratio. These ones are honest about their sizes

  def ratio_single_entry
    archive([deflated("zeros.bin", zeros(200 * MEGABYTE))])
  end

  # Every entry is below the threshold, but not all of them together
  def ratio_many_small_entries
    kernel = deflated("a.bin", zeros(MEGABYTE))
    archive(150.times.map { |i| kernel.dup.tap { |r| r.name = "%03d.bin" % i } })
  end

  # Archives inside of archives, like 42.zip. Only the innermost ones are bombs
  def nested_archives
    bomb = ratio_single_entry
    middle = archive(4.times.map { |i| deflated("bomb-#{i}.zip", bomb) })
    archive(4.times.map { |i| deflated("middle-#{i}.zip", middle) })
  end

  # ## Entry count

  # By way of Zip64
  def count_exceeds_limit
    record = stored("a.txt", "hello")
    out = place([record])
    zip64_finish(out, [record], entries: 2**40)
  end

  def count_exceeds_central_directory
    record = stored("a.txt", "hello")
    out = place([record])
    out + cdir_entry(record) + eocd(entries: 60_000, size: cdir_entry(record).bytesize, offset: out.bytesize)
  end

  # The archive claims 1 entry, but the central directory has 2
  def count_hides_entries
    records = [stored("harmless.txt", "hello"), stored("evil.exe", "boo")]
    out = place(records)
    cdir = records.map { |r| cdir_entry(r) }.join
    out + cdir + eocd(entries: 1, size: cdir.bytesize, offset: out.bytesize)
  end

  # An archive is stored inside of this one, and the comment size in its EOCD record has been changed to reach the
  # end of the outer archive. A reader looking for the first match picks the record of the inner archive
  def nested_archive_with_eocd_reaching_the_end
    inner = archive([stored("inner.txt", "I am in the inner archive")])
    out = archive([stored("report.docx", inner)])
    inner_eocd_at = out.index("PK\x05\x06".b)
    out[inner_eocd_at + 20, 2] = [out.bytesize - inner_eocd_at - 22].pack("v")
    out
  end

  # ## Archives which look different depending on the reader

  # The comment of the first EOCD record contains another one
  def differential_two_eocd_records
    harmless, evil = stored("harmless.txt", "hello"), stored("evil.exe", "boo")
    out = place([harmless, evil])
    evil_at = out.bytesize + cdir_entry(harmless).bytesize
    evil_eocd = eocd(entries: 1, size: cdir_entry(evil).bytesize, offset: evil_at)
    # The harmless central directory comes last, so that both end where they should
    out + cdir_entry(harmless) + cdir_entry(evil) +
      eocd(entries: 1, size: cdir_entry(harmless).bytesize, offset: out.bytesize, comment: evil_eocd)
  end

  # Same, but with more records in between than a reader would care to examine
  def differential_eocd_decoys
    harmless, evil = stored("harmless.txt", "hello"), stored("evil.exe", "boo")
    out = place([harmless, evil])
    evil_at = out.bytesize + cdir_entry(harmless).bytesize
    comment = eocd(entries: 1, size: cdir_entry(evil).bytesize, offset: evil_at)
    20.times { comment = eocd(entries: 1, size: 46, offset: 0, comment: comment) }
    out + cdir_entry(harmless) + cdir_entry(evil) +
      eocd(entries: 1, size: cdir_entry(harmless).bytesize, offset: out.bytesize, comment: comment)
  end

  # Going by the offset and by the size gives different central directories
  def differential_two_central_directories
    harmless, evil = stored("harmless.txt", "hello"), stored("evilware.exe", "boo")
    out = place([harmless, evil])
    first, second = cdir_entry(harmless), cdir_entry(evil)
    out + first + "gap" + second + eocd(entries: 1, size: second.bytesize, offset: out.bytesize)
  end

  # The Zip64 EOCD record has both files, the standard one just the first
  def differential_zip64_eocd
    records = [stored("harmless.txt", "hello"), stored("evil.exe", "boo")]
    out = place(records)
    zip64_finish(out, records, entries: 2, standard_entries: 1)
  end

  def differential_filename
    record = stored("harmless.txt", "hello")
    out = place([record])
    record.name = "wickedly.exe"
    finish(out, [record])
  end

  def differential_storage_mode
    record = deflated("a.txt", "hello")
    record.uncompressed_size = record.compressed_size # so that it is plausible as a stored one
    out = place([record])
    record.storage_mode = 0
    finish(out, [record])
  end

  def differential_size
    record = stored("a.txt", "hello")
    out = place([record])
    record.compressed_size = record.uncompressed_size = 3
    finish(out, [record])
  end

  def differential_unicode_path
    record = stored("harmless.txt", "hello")
    out = place([record])
    name = "../../evil.exe"
    extra = [0x7075, 5 + name.bytesize, 1, Zlib.crc32(record.name)].pack("vvCV") + name
    entry = cdir_entry(record)
    entry[30, 2] = [extra.bytesize].pack("v")
    entry << extra
    out + entry + eocd(entries: 1, size: entry.bytesize, offset: out.bytesize)
  end

  private

  def writer
    ZipKit::ZipWriter.new
  end

  def zeros(size)
    "\0".b * size
  end

  def stored(name, data)
    Record.new(name: name.b, data: data.b, crc32: Zlib.crc32(data), uncompressed_size: data.bytesize,
      compressed_size: data.bytesize, storage_mode: 0)
  end

  def deflated(name, contents)
    data = Zlib::Deflate.new(Zlib::BEST_COMPRESSION, -Zlib::MAX_WBITS).deflate(contents, Zlib::FINISH)
    Record.new(name: name.b, data: data, crc32: Zlib.crc32(contents), uncompressed_size: contents.bytesize,
      compressed_size: data.bytesize, storage_mode: 8)
  end

  def local_header(record)
    "".b.tap { |out| writer.write_local_file_header(io: out, **record.headers) }
  end

  def cdir_entry(record)
    "".b.tap { |out| writer.write_central_directory_file_header(io: out, local_file_header_location: record.offset, **record.headers) }
  end

  def eocd(entries:, size:, offset:, comment: "")
    "".b.tap do |out|
      writer.write_end_of_central_directory(io: out, start_of_central_directory_location: offset,
        central_directory_size: size, num_files_in_archive: entries, comment: comment)
    end
  end

  def place(records)
    records.each_with_object("".b) do |r, out|
      r.offset = out.bytesize
      out << local_header(r) << r.data
    end
  end

  def finish(out, records)
    cdir = records.map { |r| cdir_entry(r) }.join
    out + cdir + eocd(entries: records.length, size: cdir.bytesize, offset: out.bytesize)
  end

  def zip64_finish(out, records, entries:, standard_entries: 0xFFFF)
    cdir = records.map { |r| cdir_entry(r) }.join
    zip64_record = [0x06064b50, 44, 45, 45, 0, 0, entries, entries, cdir.bytesize, out.bytesize].pack("VQ<vvVVQ<Q<Q<Q<")
    locator = [0x07064b50, 0, out.bytesize + cdir.bytesize, 1].pack("VVQ<V")
    out + cdir + zip64_record + locator + eocd(entries: standard_entries, size: cdir.bytesize, offset: out.bytesize)
  end

  # `cdir` gives the entries for the central directory if they are not the same as the ones in the archive
  def archive(records, cdir: nil)
    out = place(records)
    cdir&.each { |r| r.offset ||= 0 }
    finish(out, cdir || records)
  end
end

EvilZips.generate_all if $PROGRAM_NAME == __FILE__
