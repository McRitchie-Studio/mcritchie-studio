# frozen_string_literal: true

module FormFill
  # A Word document (.docx): find its answer fields and write values into a
  # copy. Three shapes are read, each with its own address:
  #
  #   sdt:N        the N-th content control (text, date, drop-down, checkbox)
  #   cell:T.R.C   an empty table cell beside or under a cell of words
  #   blank:P.K    the K-th run of underscores ("Name: ______") in paragraph P
  #
  # Not read: legacy form fields (FORMTEXT), blanks drawn as underlined tabs,
  # text boxes, headers and footers. Only word/document.xml is rewritten.
  class Docx
    W = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
    W14 = "http://schemas.microsoft.com/office/word/2010/wordml"
    NS = { "w" => W, "w14" => W14 }.freeze
    PART = "word/document.xml"
    BLANK = /_{3,}/
    NOT_A_FIELD = "w:docPartObj | w:docPartList | w:citation | w:bibliography | w:equation | w:picture | w:group"
    CHECKED = 0x2612
    # Paragraphs looked through for the caption under a blank; empty ones are stepped over.
    CAPTION_REACH = 3

    def self.package?(package) = package.part?(PART)

    def initialize(package)
      @package = package
      @doc = package.xml(PART)
      index(@doc)
    end

    def fields
      if @controls.size + @paragraphs.size > Limits::MAX_CELLS
        raise Unsupported, "the document holds more paragraphs and controls than a form does; the engine does not read it"
      end

      @built = 0
      fields = control_fields + cell_fields + blank_fields
      fields.sort_by! { |f| f[:at] }
      Classify.mark_signature_dates(fields) { |a, b| (a[:at][0] - b[:at][0]).abs <= Classify.date_reach(a) || (a[:row] && a[:row] == b[:row]) }
      fields.each do |field|
        field.delete(:at)
        field.delete(:row)
      end
    end

    def text_map(limit: 600)
      @paragraphs.each_with_index.filter_map do |para, i|
        text = own_text(para)
        { "address" => "p:#{i + 1}", "text" => Classify.clip(text) } unless text.strip.empty?
      end.first(limit)
    end

    # values: { address => text }; a checkbox control takes any value and is ticked.
    def write(values)
      doc = @package.xml(PART)
      index(doc)
      blanks, others = values.partition { |address, _| address.start_with?("blank:") }
      others.each { |address, value| write_one(doc, address, value.to_s) }
      blanks.sort_by { |address, _| blank_ref(address) }.reverse_each { |address, value| write_blank(address, value.to_s) }
      index(@doc)
      @package.write(PART => doc)
    end

    # What the document shows at an address now.
    def read(address)
      case address
      when /\Asdt:(\d+)\z/ then control_text(control($1.to_i))
      when /\Acell:/ then cell_text(cell(address))
      when /\Ablank:/ then own_text(paragraph(blank_ref(address)[0]))
      else raise Unsupported, "not a Word address: #{address}"
      end
    end

    private

    # A ticked checkbox reads as the mark it was given, whatever glyph it shows.
    def control_text(sdt)
      box = sdt.at_xpath("w:sdtPr/w14:checkbox", NS)
      if box
        ticked = %w[1 true].include?(box.at_xpath("w14:checked", NS)&.attribute_with_ns("val", W14)&.value)
        return ticked ? GridFields::MARK : ""
      end
      sdt.at_xpath("w:sdtContent", NS)&.xpath(".//w:t", NS).to_a.map(&:text).join
    end

    def index(doc)
      @words = {}
      @clipped = {}
      @tokens = {}
      @around = {}
      @row_headings = {}
      @blocks = nil
      @paragraphs = doc.xpath("//w:body//w:p", NS).to_a
      @para_at = @paragraphs.each_with_index.to_h { |p, i| [ p.pointer_id, i ] }
      @controls = doc.xpath("//w:body//w:sdt", NS).reject { |sdt| sdt.at_xpath("w:sdtPr", NS)&.at_xpath(NOT_A_FIELD, NS) }
      @tables = doc.xpath("//w:body//w:tbl", NS).to_a
      @mine = @controls.to_h { |c| [ c.pointer_id, true ] }
      @w = doc.root.namespace_definitions.find { |n| n.href == W } || doc.root.namespace
    end

    def control(number) = @controls[number - 1] || raise(Unsupported, "no content control sdt:#{number}")
    def paragraph(number) = @paragraphs[number - 1] || raise(Unsupported, "no paragraph #{number}")

    def cell(address)
      t, r, c = address.delete_prefix("cell:").split(".").map(&:to_i)
      @tables[t - 1]&.xpath("w:tr", NS)&.[](r - 1)&.xpath("w:tc", NS)&.[](c - 1) || raise(Unsupported, "no table cell #{address}")
    end

    def blank_ref(address) = address.delete_prefix("blank:").split(".").map(&:to_i)

    # The w:t nodes of a paragraph or cell that are its own words: not the
    # contents of a content control inside it (a control shows placeholder text).
    def own_nodes(node)
      node.xpath(".//w:t", NS).reject { |t| t.ancestors.take_while { |a| a != node }.any? { |a| a.name == "sdt" } }
    end

    def up(node, name) = node.ancestors.find { |a| a.name == name }

    def own_text(node) = own_nodes(node).map(&:text).join
    def cell_text(node) = node.xpath(".//w:t", NS).map(&:text).join

    # The words of the N-th paragraph (from 0), and the same clipped for a
    # context. Kept: every blank of a line asks for the line and the one before.
    def para_text(index) = @words[index] ||= own_text(@paragraphs[index])
    def para_clip(index) = @clipped[index] ||= Classify.clip(para_text(index))

    def position(node)
      para = node.name == "p" ? node : (node.at_xpath(".//w:p", NS) || up(node, "p"))
      @para_at[para&.pointer_id] || 0
    end

    def table_row(node) = up(node, "tr")&.pointer_id

    def previous_text(node)
      at = position(node)
      at.positive? ? para_text(at - 1) : ""
    end

    # The caption under a node: the next line of words in its table cell, else
    # the cell below, else the next of the paragraphs that follow it. A line
    # with its own blank or control is another field, not a caption.
    def caption_under(node)
      base = up(node, "p") || node
      base = base.parent.parent while base.parent&.name == "sdtContent" && base.next_element.nil?
      next_words(base) || up(node, "tc")&.then { |cell| cell_below(cell) } || ""
    end

    def next_words(base)
      sibling = base
      CAPTION_REACH.times do
        sibling = sibling.next_element
        return nil unless sibling&.name == "p"

        text = own_text(sibling).strip
        next if text.empty? && sibling.at_xpath(".//w:sdt", NS).nil?

        return BLANK.match?(text) || sibling.at_xpath(".//w:sdt", NS) ? "" : text
      end
      nil
    end

    def cell_below(cell)
      column = cell.xpath("preceding-sibling::w:tc", NS).size
      below = up(cell, "tr")&.at_xpath("following-sibling::w:tr[1]", NS)&.xpath("w:tc", NS)&.[](column)
      text = below ? cell_text(below).strip : ""
      BLANK.match?(text) ? "" : text
    end

    # ---- content controls ----

    def kind_of(sdt)
      pr = sdt.at_xpath("w:sdtPr", NS)
      return "checkbox" if pr&.at_xpath("w14:checkbox", NS)
      return "choice" if pr&.at_xpath("w:dropDownList | w:comboBox", NS)

      pr&.at_xpath("w:date", NS) ? "date" : "text"
    end

    # Words and controls of a container in reading order: [[:text, "…"], [:sdt, node]].
    def tokens(container)
      @tokens[container.pointer_id] ||= begin
        own = own_nodes(container).to_h { |t| [ t.pointer_id, true ] }
        container.xpath(".//w:t | .//w:sdt", NS).filter_map do |node|
          if node.name == "sdt" then [ :sdt, node ] if @mine[node.pointer_id]
          elsif own[node.pointer_id] then [ :text, node.text ]
          end
        end
      end
    end

    def words(tokens) = tokens.select { |kind, _| kind == :text }.map(&:last).join.strip

    def container_of(sdt) = sdt.ancestors.find { |a| %w[tr p].include?(a.name) } || sdt.parent

    def control_fields
      numbered = @controls.each_with_index.to_h { |c, i| [ c.pointer_id, i + 1 ] }
      boxes, others = @controls.partition { |c| kind_of(c) == "checkbox" }
      fields = others.map { |sdt| control_field(sdt, numbered[sdt.pointer_id]) }
      boxes.group_by { |c| container_of(c).pointer_id }.each_value do |group|
        fields << checkbox_field(group, numbered)
      end
      fields
    end

    # A control's label is its alias (the form author's own name for it), else
    # the words printed before it, else its tag. WHO MAY ANSWER is read from all
    # three: an alias such as "Text7" or "Vendor rep" can sit on the line the
    # printed words call "Authorized Signature", and the printed words are what
    # the person signing reads.
    def control_field(sdt, number)
      Limits.tick!
      pr = sdt.at_xpath("w:sdtPr", NS)
      named = pr&.at_xpath("w:alias", NS)&.attribute_with_ns("val", W)&.value.to_s
      printed = words_before(sdt).to_s
      tag = pr&.at_xpath("w:tag", NS)&.attribute_with_ns("val", W)&.value.to_s
      said = [ named, printed, tag ].reject { |text| text.strip.empty? }
      label = said.first
      kind = kind_of(sdt)
      verdict = Classify.verdict(said + [ words_after(sdt), heading_over_control(sdt), block_heading(sdt) ], caption: caption_under(sdt))
      if kind == "text"
        kind = verdict.first ? "signature" : said.filter_map { |text| Classify.kind(text) }.first || kind
      end
      field = build("sdt:#{number}", label, kind, sdt, verdict.last, printed == label.to_s ? {} : { "printed" => printed })
      if kind == "choice"
        field["options"] = pr.xpath(".//w:listItem", NS).filter_map do |item|
          text = item.attribute_with_ns("displayText", W)&.value || item.attribute_with_ns("value", W)&.value
          { "label" => Classify.clip(text, 80), "address" => "sdt:#{number}" } unless text.to_s.strip.empty?
        end
      end
      field
    end

    def words_before(sdt)
      para = up(sdt, "p")
      if para
        text = around(para)[sdt.pointer_id]&.first.to_s
        return text unless text.empty?
      end
      cell = up(sdt, "tc") || (sdt.name == "sdt" && sdt.at_xpath("w:sdtContent/w:tc", NS) ? sdt : nil)
      left = cell&.xpath("preceding-sibling::w:tc[1]", NS)&.first
      left ? cell_text(left).strip : previous_text(sdt).strip
    end

    # The words after a line's last control: "[control] (authorized signature)".
    def words_after(sdt) = up(sdt, "p")&.then { |para| around(para)[sdt.pointer_id]&.last }.to_s

    # Each control of a line => [the words before it, the words after it if it
    # is the last], read in one pass.
    def around(para)
      @around[para.pointer_id] ||= begin
        out = {}
        before = []
        last = nil
        tokens(para).each do |kind, value|
          next before << value if kind == :text

          out[last = value.pointer_id] = [ before.join.strip, "" ]
          before = []
        end
        out[last][1] = before.join.strip if last
        out
      end
    end

    # The line over a group of boxes, unless it holds boxes or a blank itself.
    def statement_above(node)
      (1..CAPTION_REACH).each do |step|
        at = position(node) - step
        return "" if at.negative?

        text = para_text(at)
        boxes = @paragraphs[at].at_xpath(".//w:sdt", NS)
        return "" if BLANK.match?(text)
        next if text.strip.empty? || (boxes && text.strip.length <= 20)

        return boxes ? "" : text
      end
      ""
    end

    def checkbox_field(group, numbered)
      Limits.tick!
      container = container_of(group.first)
      runs = tokens(container).slice_before { |kind, node| kind == :sdt && group.include?(node) }.to_a
      question = runs.first&.first&.first == :sdt ? "" : words(runs.shift || [])
      question = previous_text(group.first).strip if question.empty?
      said = [ question, statement_above(group.first) ]
      options = runs.filter_map do |run|
        next unless run.first.first == :sdt

        label = words(run.drop(1).take_while { |kind, _| kind == :text })
        said << label
        { "label" => Classify.clip(label, 80), "address" => "sdt:#{numbered[run.first.last.pointer_id]}" }
      end
      build(options.first["address"], question, "checkbox", group.first, Classify.verdict(said).last).merge("options" => options)
    end

    # ---- table cells ----

    def cell_fields
      @tables.each_with_index.flat_map do |table, t|
        rows = table.xpath("w:tr", NS).map { |tr| tr.xpath("w:tc", NS).to_a }
        rows.each_with_index.flat_map do |cells, r|
          cells.each_with_index.filter_map do |tc, c|
            Limits.tick!
            next unless empty_cell?(tc)

            left = c.positive? ? cell_text(cells[c - 1]).strip : ""
            above = r.positive? && rows[r - 1][c] ? cell_text(rows[r - 1][c]).strip : ""
            label = [ left, above ].find { |text| !text.empty? && !BLANK.match?(text) }
            next if label.nil?

            below = rows[r + 1]&.[](c) ? cell_text(rows[r + 1][c]).strip : ""
            verdict = Classify.verdict([ label, heading_row(tc), block_heading(tc) ], caption: below)
            build("cell:#{t + 1}.#{r + 1}.#{c + 1}", label, verdict.first ? "signature" : Classify.kind(label) || "text", tc, verdict.last,
                  "left" => left, "above" => above)
          end
        end
      end
    end

    def empty_cell?(tc)
      cell_text(tc).strip.empty? && tc.at_xpath(".//w:sdt | .//w:tbl | .//w:drawing | .//w:pict", NS).nil?
    end

    # ---- blanks ----

    def blank_fields
      @paragraphs.each_with_index.flat_map do |para, p|
        Limits.tick!
        # The words between the blanks: blank K sits between words K and K + 1.
        words = para_text(p).split(BLANK, -1).map(&:strip)
        next [] if words.size < 2

        under = caption_under(para)
        last = words.size - 2
        words.each_cons(2).with_index.filter_map do |(before, after), k|
          label = [ before, after, caption_below(p), previous_caption(p) ].find { |t| !t.empty? }
          next if label.nil?

          # Words after a blank are its own when no other blank follows, or when bracketed: "____ (signature)".
          own = k == last ? after : after[/\A\([^)]*\)/]
          bare = before.empty? && after.empty?
          heading = (heading_over(p, bare: bare) || heading_row(para)) if k.zero? || bare
          verdict = Classify.verdict([ label, own, heading, block_heading(para) ], caption: under)
          build("blank:#{p + 1}.#{k + 1}", label, verdict.first ? "signature" : Classify.kind(label) || "text", para, verdict.last,
                "line" => para_clip(p))
        end
      end
    end

    # A short line right under a blank names it ("_______" over "Signature").
    def caption_below(index)
      text = @paragraphs[index + 1] ? para_text(index + 1).strip : ""
      text.length <= 40 && !BLANK.match?(text) ? text : ""
    end

    # The heading of the signature block a place to write sits in, or nil. The
    # heading right above a blank (heading_over, heading_row) is read as well: it
    # crosses from a table to the line after it, which a block does not.
    # A control may stand around a line, a cell or whole rows: the first line in
    # it tells where it is, and around a whole row any heading of the row binds it.
    def block_heading(node)
      para = node.name == "p" ? node : (up(node, "p") || node.at_xpath(".//w:p", NS))
      cell = node.name == "tc" ? node : up(para || node, "tc")
      row = cell && up(cell, "tr")
      inside = blocks[para&.pointer_id]
      return inside&.[](0) if row.nil?

      bound = blocks[row.pointer_id]
      whole = bound&.values&.first if node.at_xpath("w:sdtContent/w:tr", NS)
      inside&.[](0) || bound&.[](@cell_columns[cell.pointer_id]) || whole
    end

    # Each line outside a table, each table row, and each line of a cell that
    # holds several, => the headings that bind it.
    def blocks
      @blocks ||= begin
        @cell_columns = {}
        nodes = @paragraphs.map { |para| up(para, "tr") || para }.uniq(&:pointer_id)
        read = blocks_of(nodes) { |node| node.name == "tr" ? row_unit(node) : line_unit(node) }
        @doc.xpath("//w:tc[count(w:p) > 2]", NS).each do |cell|
          read.update(blocks_of(cell.xpath("w:p", NS).to_a) { |para| line_unit(para) })
        end
        read
      end
    end

    def blocks_of(nodes)
      units = nodes.map do |node|
        Limits.tick!
        yield node
      end
      nodes.map(&:pointer_id).zip(SignatureBlocks.call(units)).to_h
    end

    def line_unit(para)
      control = !para.at_xpath(".//w:sdt", NS).nil? || para.parent&.name == "sdtContent"
      text = para_text(@para_at[para.pointer_id])
      lined = BLANK.match?(text)
      said = (control ? words(tokens(para)) : text).gsub(BLANK, " ").strip
      SignatureBlocks::Unit.new(words: said.empty? ? [] : [ [ 0, 0, said ] ], field: control || lined, lined: lined, columns: [ 0 ])
    end

    def row_unit(row)
      cells = row.xpath("w:tc | w:sdt/w:sdtContent/w:tc", NS)
      said = cells.map { |cell| cell_text(cell) }
      lined = said.any? { |text| BLANK.match?(text) }
      control = !row.at_xpath(".//w:sdt", NS).nil?
      column = 0
      words = cells.zip(said).filter_map do |cell, text|
        first = @cell_columns[cell.pointer_id] = column
        column += span(cell)
        inside = control ? cell.xpath(".//w:sdt//w:t", NS).map(&:text).join : ""
        own = (inside.empty? ? text : text.sub(inside, " ")).gsub(BLANK, " ").strip
        [ first, column - 1, own ] unless own.empty?
      end
      SignatureBlocks::Unit.new(words: words, field: control || lined || said.any? { |t| t.strip.empty? }, lined: lined,
                                table: up(row, "tbl")&.pointer_id, columns: cells.map { |cell| @cell_columns[cell.pointer_id] })
    end

    def span(cell) = cell.at_xpath("w:tcPr/w:gridSpan", NS)&.attribute_with_ns("val", W)&.value.to_i.clamp(1, 63)

    # A signature heading over a blank ("SIGNATURE" over "________" or over
    # "Name: ________", empty lines between them or not), unless the line is the
    # caption of a field above it. Over a BARE blank only a printed blank right
    # above it makes it one, and only when that blank has no label of its own or
    # is a signature: nothing else says what the bare one is for. Over a labelled
    # blank, a field right above it does, or a signature further up.
    def heading_over(index, bare: false)
      at = words_over(index)
      return nil if at.nil? || holds_field?(at) || !Classify.signature_caption?(para_text(at))

      above = words_over(at)
      used = if bare
               above == at - 1 && BLANK.match?(para_text(above)) && (bare_line?(para_text(above)) || signature_words?(para_text(above)))
             else
               above && holds_field?(above) && (above == at - 1 || signature_words?(para_text(above)))
             end
      para_text(at).strip unless used
    end

    # The same heading, over a line whose first field is a control.
    def heading_over_control(sdt)
      para = up(sdt, "p")
      return heading_row(sdt) if para.nil?

      heading_over(position(para)) || heading_row(para) if around(para).keys.first == sdt.pointer_id
    end

    # The same heading over a table row: a row of its own ("SIGNATURE" over
    # "Name | "), or the line over the table for its first row. It binds every
    # blank of the row, for a row can hold two signers. Under a signature field,
    # or a bare "____", it is that field's caption. Kept per row.
    def heading_row(node)
      cell = node.name == "tc" ? node : up(node, "tc")
      row = cell && up(cell, "tr")
      return nil if row.nil? # not in a table

      @row_headings.fetch(row.pointer_id) { @row_headings[row.pointer_id] = read_heading_row(row) }
    end

    def read_heading_row(row)
      head = prior(row, "tr")
      if head.nil?
        first = row.at_xpath(".//w:p", NS)
        return first && heading_over(position(first))
      end

      cells = head.xpath("w:tc", NS)
      text = cell_text(cells.first).strip if cells.size == 1
      return nil if text.nil? || BLANK.match?(text) || !Classify.signature_caption?(text)

      above = prior(head, "tr")&.xpath("w:tc", NS).to_a.map { |tc| cell_text(tc).strip }
      text unless above.any? { |words| signature_words?(words) || bare_line?(words) }
    end

    # Printed blanks and nothing else.
    def bare_line?(text) = BLANK.match?(text) && text.gsub(BLANK, "").strip.empty?

    def signature_words?(text) = text.split(BLANK).any? { |words| Classify::SIGNED.match?(words.strip) }

    # The nearest earlier sibling element of that name.
    def prior(node, name)
      node = node&.previous_element
      node = node.previous_element while node && node.name != name
      node
    end

    # Whether a line has a blank or a control of its own: it is a field, not a heading.
    def holds_field?(index) = BLANK.match?(para_text(index)) || !@paragraphs[index].at_xpath(".//w:sdt", NS).nil?

    # The nearest line of words above a line, within reach, or nil.
    def words_over(index)
      (1..CAPTION_REACH).map { |step| index - step }.find { |i| i >= 0 && !para_text(i).strip.empty? }
    end

    def previous_caption(index)
      text = index.positive? ? para_text(index - 1).strip : ""
      BLANK.match?(text) ? "" : text
    end

    def build(address, label, kind, node, reason, context = {})
      Limits.tick!
      if (@built += 1) > Limits::MAX_SLOTS
        raise Unsupported, "the document has more than #{Limits::MAX_SLOTS} places to write; that is not a form the engine fills"
      end

      label = Classify.clip(label.to_s.sub(/[\s:]+\z/, ""), 300)
      context = context.transform_values { |v| Classify.clip(v) }.reject { |_, v| v.empty? }
      at = position(node)
      context["before"] = para_clip(at - 1) if at.positive? && !para_clip(at - 1).empty?
      field = { at: [ at, address ], row: table_row(node), "address" => address, "label" => label, "kind" => kind, "context" => context }
      field["owner_only"] = reason if reason
      field
    end

    # ---- writing ----

    def element(doc, name)
      doc.create_element(name).tap { |node| node.namespace = @w }
    end

    def run(doc, value)
      text = element(doc, "t")
      text.content = value
      text["xml:space"] = "preserve"
      element(doc, "r").tap { |r| r.add_child(text) }
    end

    def write_one(doc, address, value)
      case address
      when /\Asdt:(\d+)\z/ then write_control(doc, control($1.to_i), value)
      when /\Acell:/
        tc = cell(address)
        raise Unsupported, "#{address} is not empty" unless empty_cell?(tc)

        para = tc.at_xpath("w:p", NS) || tc.add_child(element(doc, "p"))
        para.add_child(run(doc, value))
      else raise Unsupported, "not a Word address: #{address}"
      end
    end

    def write_control(doc, sdt, value)
      pr = sdt.at_xpath("w:sdtPr", NS)
      content = sdt.at_xpath("w:sdtContent", NS) or raise Unsupported, "a content control has no content part"
      box = pr&.at_xpath("w14:checkbox", NS)
      value = tick(doc, box) if box
      texts = content.xpath(".//w:t", NS)
      if texts.empty?
        (content.at_xpath(".//w:p", NS) || content).add_child(run(doc, value))
      else
        texts.first.content = value
        texts.first["xml:space"] = "preserve"
        texts.drop(1).each { |t| t.content = "" }
        texts.first.parent.at_xpath("w:rPr/w:rStyle", NS)&.unlink
      end
      pr&.at_xpath("w:showingPlcHdr", NS)&.unlink
    end

    # Ticks a checkbox control; returns the character it then shows.
    def tick(doc, box)
      w14 = doc.root.namespace_definitions.find { |n| n.href == W14 } || box.namespace
      checked = box.at_xpath("w14:checked", NS) || box.prepend_child(doc.create_element("checked").tap { |n| n.namespace = w14 })
      checked.attribute_with_ns("val", W14)&.unlink
      checked["#{w14.prefix}:val"] = "1"
      code = box.at_xpath("w14:checkedState", NS)&.attribute_with_ns("val", W14)&.value
      [ code ? code.to_i(16) : CHECKED ].pack("U")
    end

    def write_blank(address, value)
      p, k = blank_ref(address)
      nodes = own_nodes(paragraph(p))
      text = nodes.map(&:text).join
      match = text.enum_for(:scan, BLANK).map { Regexp.last_match }[k - 1] or raise Unsupported, "no blank #{address}"
      from = match.begin(0)
      to = match.end(0)
      pos = 0
      placed = false
      nodes.each do |node|
        string = node.text
        a = [ from - pos, 0 ].max
        b = [ to - pos, string.length ].min
        pos += string.length
        next if a >= string.length || b <= 0 || a >= b

        node.content = string[0...a] + (placed ? "" : value) + string[b..]
        node["xml:space"] = "preserve"
        placed = true
      end
    end
  end
end
