# Synthetic files in the three shapes that stalled the form reader (epic
# cw-forms-chat, piece 7). Each is small on disk and costs seconds and hundreds
# of megabytes to read without a bound. Nothing here is a real form.
module FormFillStallFixtures
  SECTOR = 512
  END_OF_CHAIN = 0xFFFFFFFE
  FREE = 0xFFFFFFFF
  FAT_SECTOR = 0xFFFFFFFD

  # A Compound File whose `streams` directory entries ALL name the same sector
  # chain of `data_bytes`: reading each stream copies the chain again.
  def shared_chain_ole(streams: 3_000, data_bytes: 1024 * 1024, first: "Workbook")
    data_sectors = data_bytes / SECTOR
    dir_sectors = ((streams + 1) * 128 + SECTOR - 1) / SECTOR
    fat_sectors = 1
    fat_sectors += 1 while fat_sectors * (SECTOR / 4) < fat_sectors + dir_sectors + data_sectors
    raise "fixture too large for a header DIFAT" if fat_sectors > 109

    dir_start = fat_sectors
    data_start = dir_start + dir_sectors
    fat = Array.new(fat_sectors, FAT_SECTOR)
    fat += chain_links(dir_start, dir_sectors) + chain_links(data_start, data_sectors)
    fat += Array.new(fat_sectors * (SECTOR / 4) - fat.size, FREE)

    entries = [ ole_entry("Root Entry", 5, END_OF_CHAIN, 0, child: 1) ]
    streams.times do |i|
      entries << ole_entry(i.zero? ? first : "S#{i}", 2, data_start, data_bytes, right: i + 2 <= streams ? i + 2 : FREE)
    end
    directory = entries.join
    directory += "\0".b * (dir_sectors * SECTOR - directory.bytesize)

    ole_header(fat_sectors, dir_start) + fat.pack("V*") + directory + ("\x01".b * data_bytes)
  end

  # The smallest legacy Word file: a Compound File with a WordDocument stream.
  def legacy_doc = shared_chain_ole(streams: 1, data_bytes: 4096, first: "WordDocument")

  # `bytes` (an .xls) with its Workbook stream followed by `zeros` zero bytes
  # and one byte that is not zero: every four zero bytes read as an id-0 record,
  # and the old reader rescanned the rest of the stream at each one.
  def id_zero_xls(bytes, zeros: 2 * 1024 * 1024)
    ole = FormFill::Ole.new(bytes)
    ole.replace("Workbook", ole.stream("Workbook") + ("\0".b * zeros) + "\x01\0\0\0".b).to_bytes
  end

  # `bytes` (an .xls) with one more MERGEDCELLS record on its last sheet, the
  # range covering every cell an .xls sheet has.
  def huge_merge_xls(bytes)
    ole = FormFill::Ole.new(bytes)
    stream = ole.stream("Workbook")
    merged = [ FormFill::Xls::MERGEDCELLS, 10, 1, 0, 65_535, 0, 255 ].pack("vvvvvvv")
    at = last_end_record(stream)
    ole.replace("Workbook", stream.byteslice(0, at) + merged + stream.byteslice(at..)).to_bytes
  end

  # A workbook whose one merged range is the whole .xlsx grid.
  def huge_merge_xlsx
    package = Axlsx::Package.new
    package.workbook.add_worksheet(name: "Form") do |sheet|
      sheet.add_row [ "Name:", nil ]
      sheet.merge_cells("B1:XFD1048576")
    end
    package.to_stream.read
  end

  private

  def chain_links(start, count) = (0...count).map { |n| n == count - 1 ? END_OF_CHAIN : start + n + 1 }

  def ole_header(fat_sectors, dir_start)
    head = "\xD0\xCF\x11\xE0\xA1\xB1\x1A\xE1".b + ("\0".b * 16) + [ 0x3E, 3, 0xFFFE, 9, 6 ].pack("v5") + ("\0".b * 6)
    head += [ 0, fat_sectors, dir_start, 0, 4096, END_OF_CHAIN, 0, END_OF_CHAIN, 0 ].pack("V9")
    head + ((0...fat_sectors).to_a + Array.new(109 - fat_sectors, FREE)).pack("V*")
  end

  def ole_entry(name, type, start, size, child: FREE, right: FREE)
    utf16 = "#{name}\0".encode(Encoding::UTF_16LE).b
    raw = utf16 + ("\0".b * (64 - utf16.bytesize))
    raw += [ utf16.bytesize, type, 1 ].pack("vCC") + [ FREE, right, child ].pack("V3")
    raw + ("\0".b * 36) + [ start, size, 0 ].pack("V3")
  end

  # The offset of the stream's last end record: the last sheet's.
  def last_end_record(stream)
    pos = 0
    last = nil
    while pos + 4 <= stream.bytesize
      id, len = stream.byteslice(pos, 4).unpack("vv")
      break if id.zero?

      last = pos if id == FormFill::Xls::EOF_ID
      pos += 4 + len
    end
    last
  end
end
