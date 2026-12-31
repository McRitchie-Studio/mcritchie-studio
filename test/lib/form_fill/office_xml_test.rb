require "test_helper"
require_relative "../../support/form_fill_fixtures"

# [unit] FormFill on the zip formats: an .xlsx read into the same grid the .xls
# reader fills, and a .docx with its three field shapes (content controls,
# empty table cells, underscore blanks).
class FormFillOfficeXmlTest < ActiveSupport::TestCase
  include FormFillFixtures

  def doc(bytes) = FormFill::Document.new(bytes)
  def summary(bytes) = doc(bytes).fields.map { |f| [ f["address"], f["kind"], f["label"], f["owner_only"] ].compact }

  test "[unit] xlsx: fields come from lines, boxes and merged ranges, or from bare labels" do
    assert_equal [
      [ "Form!C1", "text", "Supplier legal name:" ],
      [ "Form!C2", "checkbox", "Do you require a 1099?" ],
      [ "Form!C4", "text", "Email:" ],
      [ "Form!B7", "signature", "Certified by (signature):", "signature or initials" ],
      [ "Plain!B1", "text", "Name:" ]
    ], summary(xlsx_bytes)
    pair = doc(xlsx_bytes).fields[1]["options"]
    assert_equal [ %w[Yes Form!C2], %w[No Form!E2] ], pair.map { |o| [ o["label"], o["address"] ] }
  end

  test "[unit] ownership named only by an option's label is owner-only, and a fill of any option is refused" do
    package = Axlsx::Package.new
    box = package.workbook.styles.add_style(border: { style: :thin, color: "000000" })
    package.workbook.add_worksheet(name: "Form") do |sheet|
      sheet.add_row [ "Check all that apply:", nil, "Woman-owned", nil, "Small business" ], style: [ nil, box, nil, box, nil ]
    end
    field = doc(package.to_stream.read).fields.first

    assert_equal [ "Woman-owned", "Small business" ], field["options"].map { |o| o["label"] }
    assert_equal "ownership statement", field["owner_only"]
    error = assert_raises(FormFill::Refused) { FormFill::Plan::Validator.new(fields: [ field ]).writes!(plan_of({ "Form!D1" => "Small business" })) }
    assert_match(/owner-only field/, error.message)
  end

  test "[unit] xlsx: a write is an inline string that keeps the cell's style, and other parts are untouched" do
    source = FormFill::Package.new(xlsx_bytes)
    filled = doc(xlsx_bytes).write("Form!C1" => "=Example & <Co>", "Form!E2" => "X", "Plain!B1" => "Pat Doe")
    copy = FormFill::Package.new(filled)

    cell = copy.xml("xl/worksheets/sheet1.xml").at_xpath("//m:c[@r='C1']", "m" => FormFill::Xlsx::MAIN)
    assert_equal "inlineStr", cell["t"], "text, so a leading = is never a formula"
    assert_equal source.xml("xl/worksheets/sheet1.xml").at_xpath("//m:c[@r='C1']", "m" => FormFill::Xlsx::MAIN)["s"], cell["s"]
    assert doc(filled).shows?("Form!C1", "=Example & <Co>")
    assert doc(filled).shows?("Form!E2", "X")
    assert doc(filled).shows?("Plain!B1", "Pat Doe"), "a cell the sheet never held is added"
    assert_equal source.names, copy.names
    assert_equal source.xml("xl/styles.xml").to_xml, copy.xml("xl/styles.xml").to_xml
  end

  test "[unit] xlsx: a formula is never overwritten or evaluated" do
    assert_raises(FormFill::Unsupported) { doc(xlsx_bytes).write("Form!B5" => "3") }
    assert_nil doc(xlsx_bytes).fields.find { |f| f["address"] == "Form!B5" }, "a formula cell is occupied, not a field"
  end

  test "[unit] docx: content controls, empty table cells and underscore blanks are fields" do
    assert_equal [
      [ "blank:1.1", "text", "Supplier name" ], [ "blank:1.2", "text", "Phone" ],
      [ "sdt:1", "choice", "Entity type" ], [ "sdt:2", "text", "Tax ID" ],
      [ "sdt:3", "checkbox", "Do you require a 1099?" ],
      [ "cell:1.1.2", "text", "Remit-to street" ], [ "cell:1.2.2", "text", "City" ],
      [ "blank:10.1", "signature", "Authorized Signature", "signature or initials" ],
      [ "blank:12.1", "date", "Date", "date beside a signature" ]
    ], summary(docx_bytes)
    by_address = doc(docx_bytes).fields.to_h { |f| [ f["address"], f ] }
    assert_equal %w[Corporation LLC], by_address["sdt:1"]["options"].map { |o| o["label"] }
    assert_equal [ %w[Yes sdt:3], %w[No sdt:4] ], by_address["sdt:3"]["options"].map { |o| [ o["label"], o["address"] ] }
  end

  test "[unit] docx: each shape takes its value, and a blank split across runs is replaced whole" do
    filled = doc(docx_bytes).write("blank:1.1" => "Example Fabrication LLC", "blank:1.2" => "555-0100", "sdt:1" => "LLC",
                                   "sdt:2" => "00-0000000", "sdt:4" => "X", "cell:1.2.2" => "Springfield")
    xml = FormFill::Package.new(filled).xml("word/document.xml")
    lines = xml.xpath("//w:p", "w" => W).map(&:text)

    assert_equal "Supplier name: Example Fabrication LLC Phone: 555-0100", lines[0]
    assert_equal [ "Entity type: LLC", "Tax ID: 00-0000000" ], lines[1, 2]
    assert_equal "Do you require a 1099? \u2610 Yes \u2612 No", lines[3]
    assert_equal %w[0 1], xml.xpath("//w14:checked/@w14:val", "w14" => W14).map(&:value)
    assert_equal [ "City", "Springfield" ], lines[6, 2]
    assert_nil doc(filled).fields.find { |f| f["address"] == "cell:1.2.2" }, "a filled cell is no longer a field"
    assert_empty xml.xpath("//w:sdt[.//w:t='LLC']//w:showingPlcHdr", "w" => W), "the control no longer shows placeholder text"
    assert_equal "______________", lines[9], "the signature line is as it was"
    assert_equal "<styles kept=\"yes\"/>", FormFill::Package.new(filled).xml("word/styles.xml").root.to_xml
  end

  test "[unit] a legacy Word file and a hostile zip are refused" do
    word = FormFill::Ole.new(xls_bytes)
    word.entries.find { |e| e.name == "Workbook" }.then do |entry|
      entry.raw = "WordDocument".encode("UTF-16LE").b.ljust(64, "\0".b) + [ 26 ].pack("v") + entry.raw.byteslice(66..)
      entry.name = "WordDocument"
    end
    error = assert_raises(FormFill::Unsupported) { doc(word.to_bytes) }
    assert_match(/save it as \.docx/, error.message)

    bomb = Zip::OutputStream.write_buffer(StringIO.new(+"".b)) do |out|
      out.put_next_entry("xl/workbook.xml")
      out.write("0" * (FormFill::Package::MAX_PART + 1))
    end.string
    assert_raises(FormFill::Unsupported) { doc(bomb) }
  end
end
