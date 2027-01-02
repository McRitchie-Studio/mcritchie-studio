# frozen_string_literal: true

module FormFill
  # Finds the answer fields of a spreadsheet form (.xls or .xlsx, read into
  # FormFill::Grid sheets). A spreadsheet has no field objects, so the fields
  # are read from how the form's author drew it:
  #
  #   a blank cell with a line under it          a place to write (text)
  #   a blank boxed cell left of a short label   a checkbox option; mark it "X"
  #   a blank unlocked cell on a protected sheet a place to write
  #   "Label:" with nothing to its right         a place to write, on a form drawn with no lines
  #
  # A merged range is ONE cell, addressed by its top-left: a value written into
  # any other cell of the range does not show. So "Email:" in J47:K47 is
  # answered in L47, the anchor of the range beside it, not in K47.
  #
  # The label of a place to write is the text to its left in the row; when a
  # blank comes first in its row, the caption above it; failing both, the
  # caption below. A blank with no label that touches another blank is the same
  # line carried on, and is not a field. A blank with no label at all is dropped.
  module GridFields
    MARK = "X"
    ABOVE_REACH = 2
    HEADING_REACH = 60
    HEADING_GAP = 3
    CHAIN = 8

    Slot = Struct.new(:row, :col, :last_row, :last_col, :checkbox)

    module_function

    def call(sheets)
      sheets.flat_map { |sheet| Finder.new(sheet).fields }
    end

    # Every cell that shows text, for the model to read the form's layout.
    def text_map(sheets, limit: 600)
      sheets.flat_map do |sheet|
        sheet.cells.sort.filter_map do |(row, col), cell|
          next if cell.blank?

          { "address" => Grid.address(sheet.name, row, col), "text" => Classify.clip(cell.text) }
        end
      end.first(limit)
    end

    class Finder
      def initialize(sheet)
        @sheet = sheet
        @slots = find_slots
        @at = {}
        @slots.each { |slot| each_cell(slot) { |r, c| @at[[ r, c ]] = slot } }
      end

      def fields
        boxes, blanks = @slots.partition(&:checkbox)
        fields = checkbox_fields(boxes) + text_fields(blanks)
        fields.sort_by! { |f| f.delete(:order) }
        Classify.mark_signature_dates(fields) { |a, b| (row_of(a) - row_of(b)).abs <= Classify.date_reach(a) }
        fields
      end

      private

      def row_of(field) = Grid.parse(field["address"])[1]

      def each_cell(slot)
        (slot.row..slot.last_row).each { |r| (slot.col..slot.last_col).each { |c| yield r, c } }
      end

      def unit(row, col)
        @sheet.merge_at(row, col) || [ row, col, row, col ]
      end

      def text(row, col)
        value = @sheet.text(*@sheet.anchor(row, col))
        value unless value.nil? || value.strip.empty?
      end

      def find_slots
        slots = lined_slots
        slots = colon_slots if slots.empty?
        if slots.size > Limits::MAX_SLOTS
          raise Unsupported, "sheet #{@sheet.name.inspect} has #{slots.size} places to write; that is not a form the engine fills"
        end

        slots
      end

      def lined_slots
        @sheet.cells.keys.sort.filter_map do |row, col|
          Limits.tick!
          r1, c1, r2, c2 = unit(row, col)
          next unless [ r1, c1 ] == [ row, col ]

          cells = (r1..r2).flat_map { |r| (c1..c2).map { |c| @sheet[r, c] } }.compact
          next unless cells.all?(&:blank?)

          single = r1 == r2 && c1 == c2
          box = single && cells.first.boxed && !text(row, col + 1).nil?
          writable = cells.any?(&:bottom) || (@sheet.protected && cells.first.unlocked)
          Slot.new(r1, c1, r2, c2, box) if box || writable
        end
      end

      # A form drawn with no lines at all: "Label:" and an empty cell beside it.
      def colon_slots
        @sheet.cells.keys.sort.filter_map do |row, col|
          r1, c1, r2, c2 = unit(row, col)
          next unless [ r1, c1 ] == [ row, col ] && text(row, col).to_s.strip.end_with?(":")
          next unless text(row, c2 + 1).nil?

          a1, b1, a2, b2 = unit(row, c2 + 1)
          Slot.new(a1, b1, a2, b2, false) if r1 == a1 && r2 >= a2
        end
      end

      # The nearest text to the left in the row, unless another blank comes first.
      def left_text(row, col)
        c = col - 1
        while c >= 0
          return nil if @at[[ row, c ]]

          found = text(row, c)
          return found if found

          c = unit(row, c)[1] - 1
        end
        nil
      end

      # The caption just above a blank: the first text over any of its columns.
      def caption_above(slot)
        (1..ABOVE_REACH).each do |step|
          row = slot.row - step
          break if row.negative?

          found = (slot.col..slot.last_col).filter_map { |c| text(row, c) unless @at[[ row, c ]] }.first
          return found if found
        end
        nil
      end

      # The texts over a blank's first column, nearest first, each once. Other
      # blanks are stepped over, so the list climbs from the caption to the
      # heading of the block ("Remittance (Billing) Address").
      def headings(slot)
        out = []
        (slot.row - 1).downto([ slot.row - HEADING_REACH, 0 ].max) do |row|
          found = text(row, slot.col) unless @at[[ row, slot.col ]]
          out << found if found && !out.include?(found)
          break if out.size >= CHAIN
        end
        out
      end

      def below_text(slot)
        (slot.col..slot.last_col).filter_map { |c| text(slot.last_row + 1, c) unless @at[[ slot.last_row + 1, c ]] }.first
      end

      # The lines that may caption a blank without sitting right under it: under
      # its LABEL ("Vendor rep ____" over "(Authorized Signature)" in the label's
      # column), and either place one empty row lower. A row with a blank of its
      # own holds other fields' labels, not a caption; and a line an empty row
      # away with an unlabelled blank right under it heads THAT blank.
      def captions(slot, left)
        row = slot.last_row + 1
        gap = !slot_rows[row] && row_text(row).empty?
        row += 1 if gap
        return [] if slot_rows[row] || (gap && bare_row?(row + 1))

        label = (slot.col - 1).downto(0).find { |c| text(slot.row, c) } if left
        under = (slot.col..slot.last_col).filter_map { |c| text(row, c) }.first if gap
        [ (text(row, label) if label), under ].compact
      end

      # Whether a row holds a blank with no words to its left.
      def bare_row?(row)
        @bare_rows ||= {}
        @bare_rows.fetch(row) { @bare_rows[row] = slot_rows[row].to_a.any? { |s| left_text(s.row, s.col).nil? } }
      end

      # The signature heading over a row of blanks, which binds every blank in
      # it: "SIGNATURE" over "Name ____", or over a row of names ("Vendor |
      # Buyer") over blanks with no words beside them. Read once a row.
      def heading_row(row)
        @heading_rows ||= {}
        @heading_rows.fetch(row) { @heading_rows[row] = read_heading_row(row) }
      end

      def read_heading_row(row)
        bare = row_text(row).empty?
        at = words_row_over(row)
        at = words_row_over(at) if at && bare && !signature_row?(at)
        row_text(at) if at && signature_row?(at) && !caption_row?(at, bare)
      end

      # The nearest row of words above, within reach, when no blank comes first.
      def words_row_over(row)
        (1..HEADING_GAP).each do |step|
          at = row - step
          return nil if at.negative? || slot_rows[at]
          return at unless row_text(at).empty?
        end
        nil
      end

      def signature_row?(row) = row_texts(row).one? && Classify.signature_caption?(row_text(row))

      # Whether a signature line belongs to the blank above it, not to those
      # below. Right under a blank it does, but over blanks with no words only
      # when that blank has none either. An empty row away it does in brackets;
      # without them it may be either, so both are kept: the safe side.
      def caption_row?(row, bare)
        return !bare || bare_row?(row - 1) if slot_rows[row - 1]

        slot_rows[row - 2] && row_text(row - 1).empty? && row_text(row).strip.start_with?("(")
      end

      def row_text(row) = row_texts(row).join(" | ")

      def row_texts(row)
        @row_texts ||= {}
        @row_texts[row] ||= (0..@sheet.max_col).map { |c| @sheet.anchor(row, c) }.uniq.filter_map { |r, c| text(r, c) }
      end

      def text_fields(blanks)
        blanks.filter_map do |slot|
          Limits.tick!
          left = left_text(slot.row, slot.col)
          below = below_text(slot)
          label = left || caption_above(slot) || below
          next if label.nil? # the same line carried on, or a blank no words point at

          verdict = Classify.verdict([ label, heading_row(slot.row) ], caption: [ below, *captions(slot, left) ])
          field(slot, Classify.clip(label), verdict.first ? "signature" : Classify.kind(label) || "text",
                { "left" => left, "above" => headings(slot), "below" => below }, verdict.last)
        end
      end

      def checkbox_fields(boxes)
        groups(boxes).map do |group|
          Limits.tick!
          first = group.first
          question = left_text(first.row, first.col) || caption_above(first)
          question = carried_line(first, question)
          options = group.map do |box|
            { "label" => Classify.clip(text(box.row, box.col + 1), 80), "address" => Grid.address(@sheet.name, box.row, box.col) }
          end
          said = [ question, statement_above(first) ] + group.map { |box| text(box.row, box.col + 1) }
          field(first, Classify.clip(question.to_s, 300), "checkbox", { "above" => headings(first) }, Classify.verdict(said).last, options)
        end
      end

      # The nearest row of words over a row of boxes, when it holds no blank of
      # its own: "I agree to the terms." over "Please select [ ] Yes [ ] No". A
      # row with its own boxes is another question.
      def statement_above(slot)
        (1..ABOVE_REACH).each do |step|
          row = slot.row - step
          return nil if row.negative? || slot_rows[row]

          words = row_text(row)
          return words unless words.empty?
        end
        nil
      end

      def slot_rows = @slot_rows ||= @slots.each_with_object({}) { |s, rows| (s.row..s.last_row).each { |r| (rows[r] ||= []) << s } }

      # The boxes of one question. A row may hold two questions, each with its
      # own Yes and No: words between one option's label and the next box start
      # a new question.
      def groups(boxes)
        boxes.group_by(&:row).values.flat_map do |row|
          row.sort_by(&:col).slice_when { |a, b| words_between?(a, b) }.to_a
        end
      end

      def words_between?(left, right)
        c = unit(left.row, left.col + 1)[3] + 1
        while c < right.col
          return true if text(left.row, c)

          c = unit(left.row, c)[3] + 1
        end
        false
      end

      # A question that wraps: when the row above holds only words, in the same
      # column, and does not end its sentence, it is the question's first line.
      def carried_line(slot, question)
        return question if question.nil? || slot.row.zero?

        row = slot.row - 1
        return question if @slots.any? { |s| row.between?(s.row, s.last_row) }

        col = (0..slot.col).find { |c| text(slot.row, c) == question }
        above = col && text(row, col)
        return question if above.nil? || above.strip.match?(/[.:?!]\z/)

        "#{above.strip} #{question.strip}"
      end

      def field(slot, label, kind, context, reason, options = nil)
        context = context.transform_values { |v| v.is_a?(Array) ? v.first(CHAIN).map { |t| Classify.clip(t) } : (Classify.clip(v) if v) }
        context["row"] = Classify.clip(row_text(slot.row), 300)
        out = { order: [ slot.row, slot.col ], "address" => Grid.address(@sheet.name, slot.row, slot.col),
                "label" => label, "kind" => kind, "context" => context.compact }
        out["options"] = options if options
        out["owner_only"] = reason if reason
        out
      end
    end
  end
end
