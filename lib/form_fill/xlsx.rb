# frozen_string_literal: true

module FormFill
  # An Excel workbook (.xlsx, .xlsm): read it into FormFill::Grid sheets, and
  # write strings into cells of a copy. Only the sheet parts that take a value
  # are rewritten; a written cell keeps its style and becomes an inline string,
  # so the value is text and is never read as a formula.
  class Xlsx
    MAIN = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
    REL = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    PKG_REL = "http://schemas.openxmlformats.org/package/2006/relationships"
    NS = { "m" => MAIN }.freeze

    def self.package?(package) = package.part?("xl/workbook.xml")

    attr_reader :sheets

    def initialize(package)
      @package = package
      @strings = shared_strings
      @formats = formats
      @parts = sheet_parts
      @sheets = @parts.map { |name, part| read_sheet(name, part) }
    end

    def write(values)
      by_part = Hash.new { |h, k| h[k] = {} }
      values.each do |address, value|
        name, row, col = Grid.parse(address)
        part = @parts.to_h[name] or raise Unsupported, "no sheet named #{name.inspect}"
        by_part[part][[ row, col ]] = value.to_s
      end
      changed = by_part.to_h do |part, cells|
        doc = @package.xml(part)
        cells.sort.each { |(row, col), value| write_cell(doc, row, col, value) }
        [ part, doc ]
      end
      @package.write(changed)
    end

    private

    def shared_strings
      return [] unless @package.part?("xl/sharedStrings.xml")

      @package.xml("xl/sharedStrings.xml").xpath("//m:sst/m:si", NS).map { |si| string_of(si) }
    end

    # The text of a string item, without phonetic guides.
    def string_of(node) = node.xpath("m:t | m:r/m:t", NS).map(&:text).join

    def formats
      return [] unless @package.part?("xl/styles.xml")

      styles = @package.xml("xl/styles.xml")
      borders = styles.xpath("//m:borders/m:border", NS).map do |border|
        sides = %w[left right top bottom].to_h { |side| [ side, border.at_xpath("m:#{side}", NS)&.[]("style").to_s != "" ] }
        { bottom: sides["bottom"], boxed: sides.values.all? }
      end
      styles.xpath("//m:cellXfs/m:xf", NS).map do |xf|
        border = borders[xf["borderId"].to_i] || {}
        { bottom: border[:bottom], boxed: border[:boxed], unlocked: xf.at_xpath("m:protection", NS)&.[]("locked") == "0" }
      end
    end

    # [[sheet name, part name]] in workbook order.
    def sheet_parts
      rels = @package.xml("xl/_rels/workbook.xml.rels").xpath("//r:Relationship", "r" => PKG_REL).to_h do |rel|
        target = rel["Target"].to_s
        [ rel["Id"], target.start_with?("/") ? target.delete_prefix("/") : "xl/#{target}" ]
      end
      @package.xml("xl/workbook.xml").xpath("//m:sheets/m:sheet", NS).filter_map do |sheet|
        part = rels[sheet.attribute_with_ns("id", REL)&.value]
        [ sheet["name"].to_s, part ] if part && @package.part?(part) && part.include?("worksheets/")
      end
    end

    def read_sheet(name, part)
      doc = @package.xml(part)
      sheet = Grid::Sheet.new(name)
      protection = doc.at_xpath("//m:sheetProtection", NS)
      sheet.protected = !protection.nil? && protection["sheet"] != "0"
      doc.xpath("//m:mergeCells/m:mergeCell", NS).each do |merge|
        first, last = merge["ref"].to_s.split(":")
        r1, c1 = cell_ref(first)
        r2, c2 = cell_ref(last || first)
        sheet.merges << [ r1, c1, r2, c2 ] if r1 && r2
      end
      doc.xpath("//m:sheetData/m:row/m:c", NS).each do |cell|
        row, col = cell_ref(cell["r"])
        next if row.nil?

        format = @formats[cell["s"].to_i] || {}
        sheet.cells[[ row, col ]] = Grid::Cell.new(text: cell_text(cell), bottom: format[:bottom], boxed: format[:boxed], unlocked: format[:unlocked])
      end
      sheet
    end

    def cell_ref(ref)
      match = /\A([A-Z]{1,3})(\d{1,7})\z/.match(ref.to_s) or return nil
      _, row, col = Grid.parse("s!#{match[0]}")
      [ row, col ]
    end

    def cell_text(cell)
      return "=" if cell.at_xpath("m:f", NS)

      value = cell.at_xpath("m:v", NS)&.text
      case cell["t"]
      when "s" then @strings[value.to_i].to_s
      when "inlineStr" then cell.at_xpath("m:is", NS)&.then { |is| string_of(is) }.to_s
      else value
      end
    end

    def write_cell(doc, row, col, value)
      ref = Grid.a1(row, col)
      data = doc.at_xpath("//m:sheetData", NS) or raise Unsupported, "the sheet has no cell data"
      row_node = data.xpath("m:row", NS).find { |r| r["r"].to_i == row + 1 } || add_row(doc, data, row)
      cell = row_node.xpath("m:c", NS).find { |c| c["r"] == ref } || add_cell(doc, row_node, ref, col)
      raise Unsupported, "#{ref} holds a formula; the engine does not overwrite it" if cell.at_xpath("m:f", NS)

      cell.children.each(&:unlink)
      cell["t"] = "inlineStr"
      text = doc.create_element("t", value)
      text["xml:space"] = "preserve"
      cell.add_child(doc.create_element("is")).add_child(text)
    end

    def add_row(doc, data, row)
      node = doc.create_element("row")
      node["r"] = (row + 1).to_s
      after = data.xpath("m:row", NS).find { |r| r["r"].to_i > row + 1 }
      after ? after.add_previous_sibling(node) : data.add_child(node)
    end

    def add_cell(doc, row_node, ref, col)
      node = doc.create_element("c")
      node["r"] = ref
      after = row_node.xpath("m:c", NS).find { |c| (cell_ref(c["r"]) || [ 0, -1 ])[1] > col }
      after ? after.add_previous_sibling(node) : row_node.add_child(node)
    end
  end
end
