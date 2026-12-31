# frozen_string_literal: true

require "digest"

module FormFill
  # One form file, whatever its format: its fields, its text, a write, and a
  # read-back. The format is decided by the file's own first bytes and parts,
  # never by its name.
  #
  # CUT, stated plainly: a legacy Word file (.doc) and a PDF are refused here.
  # Save a .doc as .docx in Word first. A fillable PDF is still done by hand,
  # by docs/agents/modules/form-fill.md §5.
  class Document
    FORMATS = { xls: ".xls", xlsx: ".xlsx", docx: ".docx" }.freeze

    attr_reader :format, :bytes

    def self.open(path) = new(FormFill.read_file(path))

    def initialize(bytes)
      @bytes = bytes.b
      @format, @reader = Limits.guard { detect }
    end

    def sha256 = Digest::SHA256.hexdigest(@bytes)

    def grid? = %i[xls xlsx].include?(format)

    # The owner-only floor reads option labels too ("Check all that apply: [ ] Woman-owned").
    def fields
      found = Limits.guard { grid? ? GridFields.call(@reader.sheets) : @reader.fields }
      found.each do |field|
        next if field["owner_only"] || field["options"].nil?

        reason = Classify.owner_only(field["options"].map { |o| o["label"] }.join(" | "))
        field["owner_only"] = reason if reason
      end
    end

    def text_map = Limits.guard { grid? ? GridFields.text_map(@reader.sheets) : @reader.text_map }

    # values: { address => text }. Returns the bytes of the filled copy.
    def write(values) = @reader.write(values)

    # Whether `value` shows at `address`. A Word blank is replaced by its
    # value, so there the line is searched; everywhere else it must be equal.
    def shows?(address, value)
      if grid?
        sheet_name, row, col = Grid.parse(address)
        sheet = @reader.sheets.find { |s| s.name == sheet_name }
        sheet&.text(row, col) == value
      elsif address.start_with?("blank:")
        @reader.read(address).include?(value)
      else
        @reader.read(address) == value
      end
    end

    private

    def detect
      if Ole.ole?(@bytes)
        ole = Ole.new(@bytes)
        raise Unsupported, "a legacy Word file (.doc) is not read; save it as .docx in Word first" if ole.stream("WordDocument")

        [ :xls, Xls.new(@bytes) ]
      elsif Package.zip?(@bytes)
        package = Package.new(@bytes)
        return [ :xlsx, Xlsx.new(package) ] if Xlsx.package?(package)
        return [ :docx, Docx.new(package) ] if Docx.package?(package)

        raise Unsupported, "this zip is neither an Excel workbook nor a Word document"
      elsif @bytes.start_with?("%PDF")
        raise Unsupported, "a PDF is not read by the engine yet; fill it by docs/agents/modules/form-fill.md §5"
      else
        raise Unsupported, "not a form the engine reads (.xls, .xlsx, .docx)"
      end
    end
  end
end
