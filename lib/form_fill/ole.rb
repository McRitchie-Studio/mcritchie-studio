# frozen_string_literal: true

module FormFill
  # A Compound File (OLE2), the container of a legacy .xls. Read every stream,
  # replace one, and write the file back.
  #
  # WHY IT IS WRITTEN HERE. The Mac has no LibreOffice, and the libraries that
  # rewrite an .xls (xlrd + xlutils, the spreadsheet gem) rebuild the workbook
  # from their own model and drop what the model does not hold: drawings, form
  # controls, data validation. A vendor form is mostly formatting, so the engine
  # keeps every byte it does not mean to change: FormFill::Xls patches the
  # Workbook stream record by record, and this class puts the new stream back in
  # the container beside the untouched others.
  #
  # #to_bytes lays the sectors out again from scratch (512-byte sectors) but
  # reuses each directory entry's own 128 bytes, so names, the storage tree,
  # class ids and timestamps are carried over exactly; only a stream's start
  # sector and size change.
  class Ole
    MAGIC = "\xD0\xCF\x11\xE0\xA1\xB1\x1A\xE1".b.freeze
    FREE = 0xFFFFFFFF
    END_OF_CHAIN = 0xFFFFFFFE
    FAT_SECTOR = 0xFFFFFFFD
    DIFAT_SECTOR = 0xFFFFFFFC
    LAST_REAL_SECTOR = 0xFFFFFFF9
    SECTOR = 512
    MINI_SECTOR = 64
    MINI_CUTOFF = 4096
    ENTRY = 128
    STORAGE = 1
    STREAM = 2
    ROOT = 5
    NO_SIBLING = 0xFFFFFFFF

    Entry = Struct.new(:raw, :name, :type, :left, :right, :child, :data)

    def self.ole?(bytes) = bytes.byteslice(0, 8) == MAGIC

    attr_reader :entries

    def initialize(bytes)
      @bytes = bytes.b
      raise Unsupported, "not a Compound File" unless self.class.ole?(@bytes)

      @header = @bytes.byteslice(0, SECTOR)
      raise Unsupported, "truncated Compound File" if @header.bytesize < SECTOR

      @sector_size = 1 << u16(@header, 30)
      @mini_size = 1 << u16(@header, 32)
      raise Unsupported, "unexpected sector size" unless [ 512, 4096 ].include?(@sector_size) && @mini_size == MINI_SECTOR

      @cutoff = u32(@header, 56)
      @fat = read_fat
      read_directory
    end

    # The data of a stream directly under the root, or nil.
    def stream(name) = top_level(name)&.data

    def replace(name, data)
      entry = top_level(name) or raise Error, "no stream named #{name}"
      entry.data = data.b
      self
    end

    def to_bytes
      mini, mini_fat, mini_starts = layout_mini
      big = entries.each_with_index.select { |e, _| e.type == STREAM && e.data.bytesize >= MINI_CUTOFF }
      dir_sectors = sectors_for(entries.size * ENTRY)
      mini_fat_bytes = mini_fat.pack("V*")
      chunks = [ [ :dir, dir_sectors ], [ :mini_fat, sectors_for(mini_fat_bytes.bytesize) ], [ :mini, sectors_for(mini.bytesize) ] ]
      chunks += big.map { |e, i| [ i, sectors_for(e.data.bytesize) ] }
      data_sectors = chunks.sum(&:last)
      fat_count, difat_count = fat_sizes(data_sectors)

      fat = Array.new(fat_count, FAT_SECTOR) + Array.new(difat_count, DIFAT_SECTOR)
      starts = {}
      chunks.each do |key, count|
        starts[key] = count.zero? ? END_OF_CHAIN : fat.size
        count.times { |n| fat << (n == count - 1 ? END_OF_CHAIN : fat.size + 1) }
      end
      fat.concat(Array.new(fat_count * (SECTOR / 4) - fat.size, FREE))

      out = build_header(fat_count, difat_count, starts, sectors_for(mini_fat_bytes.bytesize))
      out << fat.pack("V*")
      out << difat_sectors(fat_count, difat_count)
      out << pad(directory_bytes(starts, mini_starts, mini.bytesize))
      out << pad(mini_fat_bytes, "\xFF".b) << pad(mini)
      big.each { |e, _| out << pad(e.data) }
      out
    end

    private

    def u16(str, at) = str.byteslice(at, 2).unpack1("v")
    def u32(str, at) = str.byteslice(at, 4).unpack1("V")
    def sectors_for(bytes, size = SECTOR) = (bytes + size - 1) / size

    def pad(str, fill = "\0".b)
      rest = str.bytesize % SECTOR
      rest.zero? ? str : str + (fill * (SECTOR - rest))
    end

    def sector(number)
      data = @bytes.byteslice((number + 1) * @sector_size, @sector_size)
      raise Unsupported, "Compound File points outside itself" if data.nil? || data.empty?

      data.bytesize == @sector_size ? data : data + ("\0".b * (@sector_size - data.bytesize))
    end

    def read_fat
      difat = @header.byteslice(76, 436).unpack("V*")
      nxt = u32(@header, 68)
      limit = @bytes.bytesize / @sector_size + 1
      while nxt <= LAST_REAL_SECTOR
        raise Unsupported, "Compound File DIFAT loops" if (limit -= 1).negative?

        words = sector(nxt).unpack("V*")
        difat.concat(words[0..-2])
        nxt = words[-1]
      end
      sectors = difat.first(u32(@header, 44)).select { |s| s <= LAST_REAL_SECTOR }
      # Each FAT sector is listed once. Without this a 4 MB file naming one sector over and over costs a gigabyte.
      raise Unsupported, "Compound File lists a FAT sector twice; the file is damaged or was built to stall a reader" if sectors.uniq!

      sectors.flat_map { |s| sector(s).unpack("V*") }
    end

    # The sectors of one chain. `owned` records every sector a chain has taken:
    # a sector belongs to ONE stream, so a second claim is refused. Without it a
    # directory of many entries naming one chain reads that chain once per
    # entry, and a 1 MB file costs gigabytes.
    def chain(start, table, owned)
      out = []
      nxt = start
      while nxt <= LAST_REAL_SECTOR
        raise Unsupported, "Compound File sector chain loops" if out.size > table.size
        raise Unsupported, "Compound File streams share a sector; the file is damaged or was built to stall a reader" if owned[nxt]

        owned[nxt] = true
        out << nxt
        nxt = table[nxt] or raise Unsupported, "Compound File sector chain leaves the table"
      end
      Limits.tick!
      out
    end

    def read_chain(start) = chain(start, @fat, @owned).map { |n| sector(n) }.join

    def read_directory
      @owned = {}
      @mini_owned = {}
      dir = read_chain(u32(@header, 48))
      if dir.bytesize / ENTRY > Limits::MAX_STREAMS
        raise Unsupported, "Compound File holds #{dir.bytesize / ENTRY} directory entries; a workbook holds far fewer than #{Limits::MAX_STREAMS}"
      end

      raw = (0...(dir.bytesize / ENTRY)).map { |i| dir.byteslice(i * ENTRY, ENTRY) }
      raise Unsupported, "Compound File has no directory" if raw.empty?

      root_start = u32(raw.first, 116)
      mini = read_chain(root_start)
      mini_fat = read_chain(u32(@header, 60)).unpack("V*")
      @entries = raw.map { |bytes| entry_from(bytes, mini, mini_fat) }
    end

    def entry_from(raw, mini, mini_fat)
      name_bytes = [ u16(raw, 64) - 2, 0 ].max
      name = raw.byteslice(0, [ name_bytes, 64 ].min).force_encoding(Encoding::UTF_16LE).encode(Encoding::UTF_8, invalid: :replace, undef: :replace)
      type = raw.getbyte(66)
      Entry.new(raw, name, type, u32(raw, 68), u32(raw, 72), u32(raw, 76), type == STREAM ? stream_data(raw, mini, mini_fat) : nil)
    end

    def stream_data(raw, mini, mini_fat)
      start = u32(raw, 116)
      size = u32(raw, 120)
      raise Unsupported, "Compound File stream is larger than the file" if size > @bytes.bytesize
      return "".b if size.zero?

      data = if size < @cutoff
               chain(start, mini_fat, @mini_owned).map { |n| mini.byteslice(n * MINI_SECTOR, MINI_SECTOR).to_s }.join
             else
               read_chain(start)
             end
      data.byteslice(0, size)
    end

    # The entry named `name` among the root storage's own children.
    def top_level(name)
      seen = {}
      stack = [ entries.first&.child ]
      until stack.empty?
        index = stack.pop
        next if index.nil? || index == NO_SIBLING || seen[index] || entries[index].nil?

        seen[index] = true
        entry = entries[index]
        return entry if entry.type == STREAM && entry.name == name

        stack.push(entry.left, entry.right)
      end
      nil
    end

    def layout_mini
      mini = +"".b
      fat = []
      starts = {}
      entries.each_with_index do |entry, index|
        next unless entry.type == STREAM && entry.data.bytesize.positive? && entry.data.bytesize < MINI_CUTOFF

        count = sectors_for(entry.data.bytesize, MINI_SECTOR)
        starts[index] = fat.size
        count.times { |n| fat << (n == count - 1 ? END_OF_CHAIN : fat.size + 1) }
        mini << entry.data << ("\0".b * (count * MINI_SECTOR - entry.data.bytesize))
      end
      [ mini, fat, starts ]
    end

    # How many FAT and DIFAT sectors a file with `data` other sectors needs: the
    # FAT also maps its own sectors, so the count settles by iteration.
    def fat_sizes(data)
      fat = 1
      difat = 0
      loop do
        need = sectors_for((data + fat + difat) * 4)
        need_difat = need > 109 ? (need - 109 + 126) / 127 : 0
        return [ fat, difat ] if need == fat && need_difat == difat

        fat = need
        difat = need_difat
      end
    end

    def build_header(fat_count, difat_count, starts, mini_fat_sectors)
      head = @header.dup
      head[26, 2] = [ 3 ].pack("v")
      head[30, 2] = [ 9 ].pack("v")
      head[40, 4] = [ 0 ].pack("V")
      head[44, 4] = [ fat_count ].pack("V")
      head[48, 4] = [ starts[:dir] ].pack("V")
      head[56, 4] = [ MINI_CUTOFF ].pack("V")
      head[60, 4] = [ starts[:mini_fat] ].pack("V")
      head[64, 4] = [ mini_fat_sectors ].pack("V")
      head[68, 4] = [ difat_count.zero? ? END_OF_CHAIN : fat_count ].pack("V")
      head[72, 4] = [ difat_count ].pack("V")
      first = (0...[ fat_count, 109 ].min).to_a
      head[76, 436] = (first + Array.new(109 - first.size, FREE)).pack("V*")
      head
    end

    def difat_sectors(fat_count, difat_count)
      rest = (109...fat_count).to_a
      (0...difat_count).map do |n|
        slice = rest.slice(n * 127, 127)
        nxt = n == difat_count - 1 ? END_OF_CHAIN : fat_count + n + 1
        (slice + Array.new(127 - slice.size, FREE) + [ nxt ]).pack("V*")
      end.join
    end

    def directory_bytes(starts, mini_starts, mini_bytes)
      entries.each_with_index.map do |entry, index|
        raw = entry.raw.dup
        case entry.type
        when ROOT then place(raw, starts[:mini], mini_bytes)
        when STREAM
          size = entry.data.bytesize
          start = size.zero? ? END_OF_CHAIN : (size < MINI_CUTOFF ? mini_starts[index] : starts[index])
          place(raw, start, size)
        end
        raw
      end.join
    end

    def place(raw, start, size)
      raw[116, 4] = [ start ].pack("V")
      raw[120, 8] = [ size, 0 ].pack("VV")
    end
  end
end
