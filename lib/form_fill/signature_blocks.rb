# frozen_string_literal: true

module FormFill
  # Finds the signature blocks of a form, for Word and Excel alike. Everything
  # to fill in under a signature heading is the owner's: the name, the title and
  # the second signer's blank as much as the line itself. So is a table column
  # headed "Signature".
  #
  # A form is read as Units, top to bottom: a line of a document, or a row of a
  # table or sheet. A block opens at a line that is only a signature heading. It
  # runs for REACH units to fill in, or to the first line of words that comes
  # after one of them and an empty line. Withholding too much costs the owner a
  # few typed words; withholding too little puts words on a signature line.
  module SignatureBlocks
    REACH = 12
    # A heading that names a paper or a list, not a place to sign, binds only
    # what is right under it ("Vendor Signature Form" over "Company: ____").
    # So does a sentence ("Must be completed and signed by an officer.").
    TITLE = /\b(?:forms?|applications?|packets?|instructions?|orders?|sheets?|lists?|items?|delivery|deliveries|contacts?|information)\b|\.\s*\z/i

    # words: [[first column, last column, text], ...]. field: holds a place to
    # write, in these columns. lined: that place is drawn with a line. table:
    # which table, if any.
    Unit = Struct.new(:words, :field, :lined, :table, :columns, keyword_init: true) do
      def empty? = words.empty? && !field
      def signing? = field && words.empty?
      def names? = !field && words.any?
      def signature? = words.any? { |_, _, text| Classify::SIGNED.match?(text) }
      # One signature heading, or several side by side ("Vendor signature | Buyer signature").
      def heading = (words.first.last if words.any? && words.all? { |_, _, text| Classify.signature_caption?(text) })
    end

    module_function

    # For each unit: { column => the heading that binds it }, or nil. A heading
    # of the whole unit is the hash's default.
    # brackets: "(Authorized Signature)" is a caption of a blank above it.
    def call(units, brackets: false) = Reader.new(units, brackets).call

    class Reader
      def initialize(units, brackets)
        @units = units
        @brackets = brackets
        @following = following
        @open = 0
        @columns = {}
        @fields = units.flat_map { |unit| unit.columns.to_a }.uniq.sort
      end

      def call
        @units.each_with_index.map do |unit, i|
          Limits.tick!
          new_table(unit)
          bound = read(unit, i)
          @last = unit
          @last_field = unit if unit.field
          bound
        end
      end

      private

      # Each unit's next one that is not empty, by index.
      def following
        ahead = nil
        (@units.size - 1).downto(0).map { |i| ahead.tap { ahead = i unless @units[i].empty? } }.reverse
      end

      def after(index) = index && @following[index]

      def new_table(unit)
        @columns = {} if unit.table != @last&.table
      end

      def read(unit, index)
        return (@gap = true) && nil if unit.empty?

        heading = heading_at(unit, index)
        open_block(heading) if heading
        words_between(index) if unit.names? && !heading
        bound = bind(unit) if unit.field
        head_columns(unit) if unit.table && !(heading && unit.words.one?)
        @gap = false
        bound
      end

      def heading_at(unit, index)
        text = unit.heading
        return if text.nil? || caption?(unit, text)
        return text unless unit.field

        # "SIGNATURES | (empty)" is a field of its own, unless names and then
        # blanks follow: that is a heading row nobody merged.
        names = after(index)
        text if unit.table && names && @units[names].names? && signing_after?(names)
      end

      def signing_after?(index) = (at = after(index)) ? @units[at].signing? : false

      # Whether a signature line names the blank above it, not those below.
      def caption?(unit, text)
        return true if @brackets && @last_field && text.strip.start_with?("(")

        @last&.field && @last.table == unit.table && (@last.signature? || (@last.signing? && @last.lined))
      end

      def open_block(heading)
        @heading = heading
        @title = TITLE.match?(heading)
        @open = @title ? 1 : REACH
        @seen = @gap = false
      end

      def words_between(index)
        # "Buyer" over its blank, or a company over "By: ____": the next signer.
        return if signing_after?(index) || (!@title && (at = after(index)) && @units[at].field && @units[at].signature?)

        @open = 0 if (@seen && @gap) || @title
      end

      def bind(unit)
        return unit.columns.to_a.to_h { |c| [ c, @columns[c] ] }.compact unless @open.positive?

        @open -= 1
        @seen = true
        Hash.new(@heading)
      end

      # "Role | Signature | Date": the column under "Signature" is signed, past a
      # row of names, an empty row or a section's own row, until another row of
      # headings or a line of words after an empty row.
      def head_columns(unit)
        lone = unit.names? && unit.words.one?
        @columns = {} if lone && @gap && !Classify.signature_caption?(unit.words.first.last)
        fresh = unit.names? && !lone && !(@last&.names? && @last.table == unit.table)
        unit.words.each do |first, last, text|
          Limits.tick!
          if Classify.signature_caption?(text)
            written(first, last) { |c| @columns[c] = text } unless caption?(unit, text) || label?(unit, last)
          elsif fresh && @columns.any?
            written(first, last) { |c| @columns.delete(c) }
          end
        end
      end

      # "Signature | (empty)" is a label beside its blank, not a column's heading.
      def label?(unit, last) = unit.field && unit.words.none? { |first, _, _| first == last + 1 }

      # The columns of a span that hold a place to write anywhere in the form.
      def written(first, last)
        from = @fields.bsearch_index { |c| c >= first } || return
        from.upto(@fields.size - 1) do |i|
          break if @fields[i] > last

          yield @fields[i]
        end
      end
    end
  end
end
