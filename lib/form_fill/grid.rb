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
        @merged_cells = 0
        @protected = false
      end

      def [](row, col) = cells[[ row, col ]]
      def text(row, col) = cells[[ row, col ]]&.text

      # Sets one cell, the way both readers do. A sheet past Limits::MAX_CELLS is
      # refused: it is a data table, not a form.
      def put(row, col, cell)
        if cells.size >= Limits::MAX_CELLS && !cells.key?([ row, col ])
          raise Unsupported, "sheet #{name.inspect} holds more than #{Limits::MAX_CELLS} cells; that is not a form the engine fills"
        end

        Limits.tick! if (cells.size % 4096).zero?
        @max_col = nil
        cells[[ row, col ]] = cell
      end

      # Records one merged range. A range is looked up cell by cell, so its size
      # is bounded here: one range over a whole sheet (16 million cells in an
      # .xls, 17 billion in an .xlsx) stalled the field finder.
      def add_merge(r1, c1, r2, c2)
        r1, r2 = [ r1, r2 ].minmax
        c1, c2 = [ c1, c2 ].minmax
        area = (r2 - r1 + 1) * (c2 - c1 + 1)
        @merged_cells += area
        if area > Limits::MAX_MERGE_AREA || @merged_cells > Limits::MAX_MERGED_CELLS || merges.size >= Limits::MAX_MERGES
          raise Unsupported, "sheet #{name.inspect} merges more cells than a form does (one range of #{area}); the engine does not read it"
        end

        @merge_index = nil
        merges << [ r1, c1, r2, c2 ]
      end

      # The merged range [r1, c1, r2, c2] that holds the cell, or nil. The first
      # range listed wins where two overlap.
      def merge_at(row, col) = merge_index[[ row, col ]]

      # Where a value written "at" this cell really lands: the top-left cell of
      # its merged range. A value in any other cell of the range is not shown.
      def anchor(row, col)
        merge = merge_at(row, col)
        merge ? [ merge[0], merge[1] ] : [ row, col ]
      end

      def rows = cells.keys.map(&:first).uniq.sort
      def max_col = @max_col ||= (cells.keys.map(&:last).max || 0)

      private

      def merge_index
        @merge_index ||= merges.each_with_object({}) do |merge, index|
          r1, c1, r2, c2 = merge
          (r1..r2).each { |r| (c1..c2).each { |c| index[[ r, c ]] ||= merge } }
          Limits.tick!
        end
      end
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
