# frozen_string_literal: true

module FormFill
  # A legacy Excel workbook (.xls, BIFF8): read it into FormFill::Grid sheets,
  # and write strings into cells of a copy.
  #
  # WRITING IS A PATCH, NOT A REBUILD. The Workbook stream is a list of records.
  # #write changes only these, and copies every other record byte for byte, so
  # fonts, borders, merged ranges, drawings, print setup and protection all
  # survive:
  #   - the cell's own record (BLANK, a slice of MULBLANK, or an old value)
  #     becomes a LABELSST that keeps the cell's format index;
  #   - the new strings are appended to the shared string table (SST) in a
  #     CONTINUE record of their own, and the two counts in the SST go up;
  #   - BOUNDSHEET offsets are recomputed, because the sheets moved;
  #   - EXTSST, INDEX and DBCELL are dropped. They are lookup accelerators that
  #     hold stream offsets, Excel rebuilds them on save, and a workbook without
  #     them opens (xlwt has never written them).
  #
  # Nothing in the file is executed: formulas are never evaluated (a formula
  # cell reads as "occupied"), and macros and external links are never followed.
  class Xls
    BOF = 0x0809
    EOF_ID = 0x000A
    CONTINUE = 0x003C
    BOUNDSHEET = 0x0085
    SST = 0x00FC
    EXTSST = 0x00FF
    XF = 0x00E0
    INDEX = 0x020B
    DBCELL = 0x00D7
    ROW = 0x0208
    DIMENSIONS = 0x0200
    BLANK = 0x0201
    MULBLANK = 0x00BE
    LABELSST = 0x00FD
    LABEL = 0x0204
    RK = 0x027E
    MULRK = 0x00BD
    NUMBER = 0x0203
    FORMULA = 0x0006
    STRING = 0x0207
    BOOLERR = 0x0205
    MERGEDCELLS = 0x00E5
    PROTECT = 0x0012
    WINDOW2 = 0x023E
    SINGLE_CELL = [ BLANK, LABELSST, LABEL, RK, NUMBER, BOOLERR, FORMULA ].freeze
    CELL = (SINGLE_CELL + [ MULBLANK, MULRK ]).freeze
    MAX_RECORD = 8224
    # The longest value one cell takes here: one string must fit one CONTINUE record.
    MAX_VALUE = 4000
    DEFAULT_XF = 15

    Record = Struct.new(:id, :data)

    def self.xls?(bytes) = Ole.ole?(bytes)

    attr_reader :sheets

    def initialize(bytes)
      @ole = Ole.new(bytes)
      @stream = @ole.stream("Workbook")
      raise Unsupported, "this .xls is older than Excel 97 (no Workbook stream); open and re-save it in Excel" if @stream.nil?

      @records = self.class.records(@stream)
      raise Unsupported, "the Workbook stream is not BIFF8" unless @records.first&.id == BOF && @records.first.data.unpack1("v") == 0x0600

      read_globals
      @sheets = @bounds.map { |bound| read_sheet(bound) }
    end

    # The stream's records. Zero padding after the last sheet is not a record:
    # where the padding starts is found ONCE (the last byte that is not zero),
    # because looking again at every empty record made a run of them cost the
    # square of its length.
    def self.records(stream)
      out = []
      pos = 0
      last_data = stream.rindex(/[^\0]/n) || -1
      while pos + 4 <= stream.bytesize
        break if pos > last_data

        id, len = stream.byteslice(pos, 4).unpack("vv")
        raise Unsupported, "a workbook record runs past the end of the stream" if pos + 4 + len > stream.bytesize
        if out.size >= Limits::MAX_RECORDS
          raise Unsupported, "the workbook holds more than #{Limits::MAX_RECORDS} records; that is not a form the engine fills"
        end

        out << Record.new(id, stream.byteslice(pos + 4, len))
        pos += 4 + len
        Limits.tick! if (out.size % 4096).zero?
      end
      out
    end

    # values: { "Sheet!L47" => "text" }. Returns the bytes of a new .xls. Each
    # address must be the top-left cell of its merged range (the extractor only
    # hands out such addresses), and must not hold a formula.
    def write(values)
      by_sheet = Hash.new { |h, k| h[k] = {} }
      values.each do |address, value|
        name, row, col = Grid.parse(address)
        raise Unsupported, "no sheet named #{name.inspect}" unless @bounds.any? { |b| b[:name] == name && b[:worksheet] }
        raise Unsupported, "#{address}: a value is at most #{MAX_VALUE} characters" if value.to_s.length > MAX_VALUE
        raise Unsupported, "#{address}: only columns A to IV and rows 1 to 65536 exist in an .xls" if col > 255 || row > 65_535

        by_sheet[name][[ row, col ]] = value.to_s
      end
      strings = by_sheet.values.flat_map(&:values).uniq
      index_of = strings.each_with_index.to_h { |s, i| [ s, @sst_count + i ] }
      cells = by_sheet.values.sum(&:size)

      globals = patch_globals(strings, cells)
      sheet_parts = @bounds.map do |bound|
        patch_sheet(bound, by_sheet.fetch(bound[:name], {}).transform_values { |v| index_of.fetch(v) })
      end
      @ole.replace("Workbook", assemble(globals, sheet_parts)).to_bytes
    end

    private

    def read_globals
      @bounds = []
      @xfs = []
      strings = nil
      globals_end = @records.index { |r| r.id == EOF_ID } or raise Unsupported, "the workbook has no end record"
      @records[0..globals_end].each_with_index do |rec, i|
        case rec.id
        when BOUNDSHEET then @bounds << boundsheet(rec, i)
        when XF then @xfs << xf(rec.data)
        when SST then strings = read_sst(i)
        end
      end
      @strings = strings || []
      @sst_count = @strings.size
      @globals_end = globals_end
      locate_sheets
    end

    def boundsheet(rec, index)
      pos, _visibility, type, cch, flags = rec.data.unpack("VCCCC")
      raw = rec.data.byteslice(8, flags & 1 == 1 ? cch * 2 : cch).to_s
      { index: index, pos: pos, worksheet: type.zero?, name: decode(raw, flags & 1 == 1) }
    end

    # Each sheet's records, by walking the stream offset BOUNDSHEET names.
    def locate_sheets
      offsets = []
      pos = 0
      @records.each do |rec|
        offsets << pos
        pos += 4 + rec.data.bytesize
      end
      @bounds.each do |bound|
        first = offsets.index(bound[:pos])
        raise Unsupported, "sheet #{bound[:name].inspect} does not start where the workbook says" unless first && @records[first].id == BOF

        depth = 0
        last = (first...@records.size).find do |i|
          depth += 1 if @records[i].id == BOF
          depth -= 1 if @records[i].id == EOF_ID
          depth.zero?
        end
        raise Unsupported, "sheet #{bound[:name].inspect} has no end record" unless last

        bound[:range] = first..last
      end
      ranges = @bounds.map { |b| b[:range] }.sort_by(&:first)
      contiguous = ranges.each_cons(2).all? { |a, b| a.last + 1 == b.first }
      unless ranges.empty? || (ranges.first.first == @globals_end + 1 && ranges.last.last == @records.size - 1 && contiguous)
        raise Unsupported, "the workbook holds records outside its sheets"
      end
    end

    def decode(raw, wide)
      return raw.dup.force_encoding(Encoding::UTF_16LE).encode(Encoding::UTF_8, invalid: :replace, undef: :replace) if wide

      raw.dup.force_encoding(Encoding::ISO_8859_1).encode(Encoding::UTF_8)
    end

    # One XF (cell format) record: is the cell unlocked, and which borders it has.
    def xf(data)
      return { unlocked: false, bottom: false, boxed: false } if data.bytesize < 14

      locked = data.byteslice(4, 2).unpack1("v") & 1 == 1
      lines = data.byteslice(10, 2).unpack1("v")
      sides = [ lines & 0xF, (lines >> 4) & 0xF, (lines >> 8) & 0xF, (lines >> 12) & 0xF ]
      { unlocked: !locked, bottom: sides[3].positive?, boxed: sides.all?(&:positive?) }
    end

    # The shared strings. A string may run across CONTINUE records; each
    # continuation restates the one-byte "wide" flag.
    def read_sst(index)
      chunks = [ @records[index].data.byteslice(8..).to_s ]
      i = index + 1
      while @records[i]&.id == CONTINUE
        chunks << @records[i].data
        i += 1
      end
      @sst_last = i - 1
      unique = @records[index].data.byteslice(4, 4).to_s.unpack1("V").to_i
      reader = ChunkReader.new(chunks)
      Array.new([ unique, 1_000_000 ].min) { reader.string }
    rescue ChunkReader::Exhausted
      raise Unsupported, "the shared string table is cut short"
    end

    # Reads BIFF8 strings out of a record and its CONTINUE records.
    class ChunkReader
      class Exhausted < StandardError; end

      def initialize(chunks)
        @chunks = chunks
        @chunk = 0
        @pos = 0
      end

      def string
        advance if left.zero?
        cch = take(2).unpack1("v")
        flags = take(1).unpack1("C")
        runs = flags & 0x08 == 0 ? 0 : take(2).unpack1("v")
        ext = flags & 0x04 == 0 ? 0 : take(4).unpack1("V")
        wide = flags & 1 == 1
        out = +""
        while cch.positive?
          if left.zero?
            advance
            wide = take(1).unpack1("C") & 1 == 1
          end
          n = [ cch, left / (wide ? 2 : 1) ].min
          raise Exhausted if n.zero?

          raw = take(n * (wide ? 2 : 1))
          out << raw.force_encoding(wide ? Encoding::UTF_16LE : Encoding::ISO_8859_1).encode(Encoding::UTF_8, invalid: :replace, undef: :replace)
          cch -= n
        end
        skip(runs * 4 + ext)
        out
      end

      private

      def left = @chunks[@chunk].bytesize - @pos

      def advance
        @chunk += 1
        @pos = 0
        raise Exhausted if @chunks[@chunk].nil?
      end

      def take(count)
        advance if left.zero?
        raise Exhausted if left < count

        @pos += count
        @chunks[@chunk].byteslice(@pos - count, count)
      end

      def skip(count)
        while count.positive?
          advance if left.zero?
          step = [ count, left ].min
          @pos += step
          count -= step
        end
      end
    end

    def read_sheet(bound)
      sheet = Grid::Sheet.new(bound[:name])
      return sheet unless bound[:worksheet]

      depth = 0
      pending = nil
      @records[bound[:range]].each do |rec|
        depth += 1 if rec.id == BOF
        depth -= 1 if rec.id == EOF_ID
        next unless depth == 1 # an embedded chart's records are not cells

        case rec.id
        when MERGEDCELLS
          count = rec.data.unpack1("v").to_i
          rec.data.byteslice(2..).to_s.unpack("v*").each_slice(4).first(count).each do |r1, r2, c1, c2|
            sheet.add_merge(r1, c1, r2, c2) if c2
          end
        when PROTECT then sheet.protected = rec.data.unpack1("v").to_i != 0
        when STRING then pending&.then { |cell| cell.text = inline_string(rec.data, 0) }
        else pending = read_cell(sheet, rec) if CELL.include?(rec.id)
        end
      end
      sheet
    end

    def read_cell(sheet, rec)
      row, col, xf_index = rec.data.unpack("vvv")
      case rec.id
      when BLANK then put(sheet, row, col, xf_index, nil)
      when MULBLANK
        xfs = rec.data.byteslice(4...-2).to_s.unpack("v*")
        xfs.each_with_index { |x, i| put(sheet, row, col + i, x, nil) }
        nil
      when LABELSST then put(sheet, row, col, xf_index, @strings[rec.data.byteslice(6, 4).unpack1("V")].to_s)
      when LABEL then put(sheet, row, col, xf_index, inline_string(rec.data, 6))
      when RK then put(sheet, row, col, xf_index, rk(rec.data.byteslice(6, 4).unpack1("V")))
      when MULRK
        body = rec.data.byteslice(4...-2).to_s
        (0...(body.bytesize / 6)).each do |i|
          x, value = body.byteslice(i * 6, 6).unpack("vV")
          put(sheet, row, col + i, x, rk(value))
        end
        nil
      when NUMBER then put(sheet, row, col, xf_index, number(rec.data.byteslice(6, 8).unpack1("E")))
      when BOOLERR then put(sheet, row, col, xf_index, rec.data.getbyte(6).to_s)
      when FORMULA then put(sheet, row, col, xf_index, "=")
      end
    end

    def put(sheet, row, col, xf_index, text)
      format = @xfs[xf_index] || {}
      sheet.put(row, col, Grid::Cell.new(text: text, bottom: format[:bottom], boxed: format[:boxed], unlocked: format[:unlocked]))
    end

    def inline_string(data, at)
      cch, flags = data.byteslice(at, 3).to_s.unpack("vC")
      return "" if cch.nil?

      wide = flags.to_i & 1 == 1
      decode(data.byteslice(at + 3, wide ? cch * 2 : cch).to_s, wide)
    end

    def rk(value)
      number = if value & 2 == 2
                 (value >> 2) - (value & 0x80000000 == 0 ? 0 : 0x40000000)
               else
                 [ 0, value & 0xFFFFFFFC ].pack("VV").unpack1("E")
               end
      number(value & 1 == 1 ? number / 100.0 : number)
    end

    def number(value) = value.to_f == value.to_i ? value.to_i.to_s : value.to_s

    # ---- writing ----

    def rec(id, data) = Record.new(id, data)

    def patch_globals(strings, cells)
      out = []
      @records[0..@globals_end].each_with_index do |record, i|
        next if record.id == EXTSST

        if record.id == SST
          total, unique = record.data.unpack("VV")
          out << rec(SST, [ total + cells, unique + strings.size ].pack("VV") + record.data.byteslice(8..).to_s)
        else
          out << record
        end
        out.concat(string_records(strings)) if i == @sst_last
      end
      return out if @sst_last || strings.empty?

      # A workbook with no string table yet: give it one, before the end record.
      table = string_records(strings)
      head = rec(SST, [ cells, strings.size ].pack("VV") + table.shift.data)
      out.insert(-2, head, *table)
      out
    end

    # CONTINUE records holding the new strings, each string whole in one record.
    def string_records(strings)
      records = []
      current = +"".b
      strings.each do |string|
        packed = pack_string(string)
        if current.bytesize + packed.bytesize > MAX_RECORD
          records << rec(CONTINUE, current)
          current = +"".b
        end
        current << packed
      end
      records << rec(CONTINUE, current) unless current.empty?
      records
    end

    def pack_string(string)
      utf16 = string.encode(Encoding::UTF_16LE, invalid: :replace, undef: :replace)
      [ utf16.bytesize / 2, 1 ].pack("vC") + utf16.b
    end

    def patch_sheet(bound, writes)
      records = @records[bound[:range]].reject { |r| [ INDEX, DBCELL ].include?(r.id) }
      return records if writes.empty?

      row_xf = {}
      records.each { |r| row_xf[r.data.unpack1("v")] = r if r.id == ROW }
      writes.sort.each { |(row, col), isst| write_cell(records, row, col, isst, row_xf) }
      widen_dimensions(records, writes.keys)
      records
    end

    def write_cell(records, row, col, isst, rows)
      at = cell_index(records, row, col)
      if at
        record = records[at]
        r, first = record.data.unpack("vv")
        case record.id
        when FORMULA, MULRK
          raise Unsupported, "#{Grid.a1(row, col)} holds a formula or a number run; the engine does not overwrite it"
        when MULBLANK
          xfs = record.data.byteslice(4...-2).unpack("v*")
          i = col - first
          parts = [ blank_run(r, first, xfs[0...i]), label(row, col, xfs[i], isst), blank_run(r, col + 1, xfs[(i + 1)..]) ]
          records[at, 1] = parts.compact
        else
          records[at] = label(row, col, record.data.byteslice(4, 2).unpack1("v"), isst)
        end
      else
        insert_cell(records, row, col, isst, rows)
      end
    end

    def label(row, col, xf_index, isst) = rec(LABELSST, [ row, col, xf_index, isst ].pack("vvvV"))

    def blank_run(row, first, xfs)
      return nil if xfs.nil? || xfs.empty?
      return rec(BLANK, [ row, first, xfs.first ].pack("vvv")) if xfs.size == 1

      rec(MULBLANK, [ row, first ].pack("vv") + xfs.pack("v*") + [ first + xfs.size - 1 ].pack("v"))
    end

    # The index of the top-level cell record that covers (row, col), or nil.
    def cell_index(records, row, col)
      each_cell(records) do |record, i|
        r, first = record.data.unpack("vv")
        next unless r == row

        last = [ MULBLANK, MULRK ].include?(record.id) ? record.data.byteslice(-2, 2).unpack1("v") : first
        return i if col.between?(first, last)
      end
      nil
    end

    def each_cell(records)
      depth = 0
      records.each_with_index do |record, i|
        depth += 1 if record.id == BOF
        depth -= 1 if record.id == EOF_ID
        yield record, i if depth == 1 && CELL.include?(record.id)
      end
    end

    # A cell with no record of its own. It goes before the first cell that sorts
    # after it, so cells stay in row-then-column order; its format is the row's.
    def insert_cell(records, row, col, isst, rows)
      row_record = rows[row]
      xf_index = DEFAULT_XF
      if row_record
        flags, ixfe = row_record.data.byteslice(12, 4).unpack("vv")
        xf_index = ixfe & 0x0FFF if flags & 0x0080 != 0
        first, last = row_record.data.byteslice(2, 4).unpack("vv")
        row_record.data = row_record.data.dup.tap { |d| d[2, 4] = [ [ first, col ].min, [ last, col + 1 ].max ].pack("vv") }
      end
      after = nil
      each_cell(records) do |record, i|
        r, c = record.data.unpack("vv")
        after ||= i if ([ r, c ] <=> [ row, col ]) == 1
      end
      new_records = [ label(row, col, xf_index, isst) ]
      at = after || insertion_tail(records)
      unless row_record
        rows[row] = rec(ROW, [ row, col, col + 1, 0x00FF, 0, 0, 0x0100, DEFAULT_XF ].pack("v8"))
        records.insert(first_cell_or(records, at), rows[row])
        at += 1
      end
      records.insert(at, *new_records)
    end

    def first_cell_or(records, fallback)
      each_cell(records) { |_, i| return i }
      fallback
    end

    # Where cells end: after the last cell record and what trails it (a formula's
    # STRING), else before WINDOW2, else before the sheet's end record.
    def insertion_tail(records)
      last = nil
      each_cell(records) { |_, i| last = i }
      if last
        last += 1
        last += 1 while [ STRING, CONTINUE ].include?(records[last]&.id)
        return last
      end
      records.index { |r| r.id == WINDOW2 } || records.size - 1
    end

    def widen_dimensions(records, cells)
      dims = records.find { |r| r.id == DIMENSIONS && r.data.bytesize >= 12 } or return
      r1, r2, c1, c2 = dims.data.unpack("VVvv")
      rows = cells.map(&:first)
      cols = cells.map(&:last)
      head = [ [ r1, rows.min ].min, [ r2, rows.max + 1 ].max, [ c1, cols.min ].min, [ c2, cols.max + 1 ].max ].pack("VVvv")
      dims.data = head + dims.data.byteslice(12..).to_s
    end

    def assemble(globals, sheet_parts)
      size = ->(records) { records.sum { |r| 4 + r.data.bytesize } }
      pos = size.call(globals)
      starts = sheet_parts.map { |part| pos.tap { pos += size.call(part) } }
      bounds = @bounds.each_with_index.to_h { |b, i| [ @records[b[:index]], starts[i] ] }
      out = +"".b
      globals.each do |record|
        data = bounds.key?(record) ? [ bounds[record] ].pack("V") + record.data.byteslice(4..) : record.data
        out << [ record.id, data.bytesize ].pack("vv") << data
      end
      sheet_parts.each { |part| part.each { |record| out << [ record.id, record.data.bytesize ].pack("vv") << record.data } }
      out
    end
  end
end
