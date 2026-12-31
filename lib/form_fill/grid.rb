# frozen_string_literal: true

module FormFill
  # A spreadsheet as the field finder sees it: per sheet, the cells that hold
  # text or formatting, and the merged ranges. FormFill::Xls and FormFill::Xlsx
  # both read into this, so one set of rules (FormFill::GridFields) finds the
  # answer cells of either format.
  module Grid
    # text: what the cell shows, nil when blank. bottom: it has a bottom border
    # (a write-on line). boxed: borders on all four sides. unlocked: the form's
    # author left it editable under sheet protection.
    Cell = Struct.new(:text, :bottom, :boxed, :unlocked, keyword_init: true) do
      def blank? = text.nil? || text.strip.empty?
    end

    class Sheet
      attr_reader :name, :cells, :merges
      attr_accessor :protected

      def initialize(name)
        @name = name
        @cells = {}
        @merges = []
        @protected = false
      end

      def [](row, col) = cells[[ row, col ]]
      def text(row, col) = cells[[ row, col ]]&.text

      # The merged range [r1, c1, r2, c2] that holds the cell, or nil.
      def merge_at(row, col)
        merges.find { |r1, c1, r2, c2| row.between?(r1, r2) && col.between?(c1, c2) }
      end

      # Where a value written "at" this cell really lands: the top-left cell of
      # its merged range. A value in any other cell of the range is not shown.
      def anchor(row, col)
        merge = merge_at(row, col)
        merge ? [ merge[0], merge[1] ] : [ row, col ]
      end

      def rows = cells.keys.map(&:first).uniq.sort
      def max_col = cells.keys.map(&:last).max || 0
    end

    module_function

    def column_name(col)
      name = +""
      n = col + 1
      while n.positive?
        n, rem = (n - 1).divmod(26)
        name.prepend((65 + rem).chr)
      end
      name
    end

    def a1(row, col) = "#{column_name(col)}#{row + 1}"

    def address(sheet_name, row, col) = "#{sheet_name}!#{a1(row, col)}"

    # "Sheet name!L47" -> ["Sheet name", 46, 11]. The sheet name may itself hold "!".
    def parse(address)
      sheet, bang, cell = address.to_s.rpartition("!")
      match = /\A([A-Z]{1,3})([1-9]\d{0,6})\z/.match(cell)
      raise Error, "not a cell address: #{address.inspect}" if bang.empty? || match.nil?

      col = match[1].each_char.reduce(0) { |sum, ch| sum * 26 + (ch.ord - 64) } - 1
      [ sheet, match[2].to_i - 1, col ]
    end
  end
end
