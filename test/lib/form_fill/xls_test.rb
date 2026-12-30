require "test_helper"
require_relative "../../support/form_fill_fixtures"

# [unit] FormFill on a legacy .xls: the Compound File container, the BIFF8
# reader, the field finder's reading of lines, boxes and merged ranges, and the
# record patch that writes a value and leaves every other byte of the sheet.
class FormFillXlsTest < ActiveSupport::TestCase
  include FormFillFixtures

  X = FormFill::Xls

  def fields(bytes = xls_bytes) = FormFill::Document.new(bytes).fields
  def by_address(bytes = xls_bytes) = fields(bytes).to_h { |f| [ f["address"], f ] }

  # The stream's records as [id, bytes] pairs.
  def records(bytes)
    X.records(FormFill::Ole.new(bytes).stream("Workbook")).map { |r| [ r.id, r.data ] }
  end

  test "[unit] the container reads back every stream it wrote, at any stream size" do
    ole = FormFill::Ole.new(xls_bytes)
    small = ole.stream("Workbook")
    assert_equal small, FormFill::Ole.new(ole.to_bytes).stream("Workbook")

    big = small + ("\0".b * 9_000) # past the 4096-byte cutoff: out of the mini stream
    grown = FormFill::Ole.new(ole.replace("Workbook", big).to_bytes)
    assert_equal big, grown.stream("Workbook")
    assert_equal ole.entries.map(&:name), grown.entries.map(&:name)
  end

  test "[unit] extract names every answer field of the form with its address and kind" do
    found = fields.map { |f| [ f["address"], f["kind"], f["label"] ] }

    assert_equal [
      [ "Form!C3", "text", "Supplier legal name:" ], [ "Form!C4", "text", "Doing business as:" ],
      [ "Form!C6", "checkbox", "Organization (check one):" ], [ "Form!E8", "checkbox", "Do you require a 1099?" ],
      [ "Form!E9", "checkbox", "Is your business woman owned?" ],
      [ "Form!A13", "text", "Street Address" ], [ "Form!F13", "text", "Name" ],
      [ "Form!A15", "text", "City" ], [ "Form!C15", "text", "State" ], [ "Form!D15", "text", "Zip" ],
      [ "Form!H17", "text", "Email:" ], [ "Form!C19", "text", "Tax ID:" ],
      [ "Form!A23", "signature", "Authorized Signature" ], [ "Form!F23", "date", "Date" ],
      [ "Terms!B1", "text", "Payment terms:" ]
    ], found
  end

  test "[unit] a label beside a merged range is answered in the range's top-left cell" do
    email = by_address["Form!H17"]

    assert_equal "Email:", email["label"], "the label is the merged F17:G17"
    assert_nil by_address["Form!G17"], "G17 is inside the label's own range"
    assert_nil by_address["Form!I17"], "I17 is inside the answer's range; only its anchor is a field"
  end

  test "[unit] a checkbox pair is an empty boxed cell left of each option's label" do
    pair = by_address["Form!E8"]

    assert_equal [ { "label" => "Yes", "address" => "Form!E8" }, { "label" => "No", "address" => "Form!G8" } ], pair["options"]
    assert_equal %w[Corporation Partnership], by_address["Form!C6"]["options"].map { |o| o["label"] }
  end

  test "[unit] captions above and below name a line, and a line no words point at is not a field" do
    assert_equal [ "Street Address", "Remit-To Address" ], by_address["Form!A13"]["context"]["above"].first(2)
    assert_equal [ "Name", "Billing Contact" ], by_address["Form!F13"]["context"]["above"].first(2)
    assert_equal "Authorized Signature", by_address["Form!A23"]["context"]["below"]
    assert_nil by_address["Form!E15"], "E15 only carries the Zip line on"
  end

  test "[unit] signature, the date beside it and an ownership statement are owner-only" do
    owner_only = fields.select { |f| f["owner_only"] }.to_h { |f| [ f["address"], f["owner_only"] ] }

    assert_equal({ "Form!E9" => "ownership statement", "Form!A23" => "signature or initials",
                   "Form!F23" => "date beside a signature" }, owner_only)
  end

  test "[unit] a write lands in the cell and changes no other cell, merge or format" do
    before = X.new(xls_bytes)
    after = X.new(before.write("Form!C3" => "Example Fabrication LLC", "Form!G8" => "X", "Terms!B1" => "Net 30"))

    assert_equal "Example Fabrication LLC", after.sheets[0].text(2, 2)
    assert_equal "X", after.sheets[0].text(7, 6)
    assert_equal "Net 30", after.sheets[1].text(0, 1), "the second sheet's offset was recomputed"
    before.sheets.zip(after.sheets).each do |was, now|
      changed = (was.cells.keys | now.cells.keys).reject { |key| was.cells[key] == now.cells[key] }
      assert_equal now.name == "Form" ? [ [ 2, 2 ], [ 7, 6 ] ] : [ [ 0, 1 ] ], changed.sort
      assert_equal was.merges, now.merges
    end
    assert after.sheets[0][2, 2].bottom, "the written cell kept its own format (the line under it)"
  end

  test "[unit] the patch replaces only cell records and appends to the string table" do
    was = records(xls_bytes)
    now = records(X.new(xls_bytes).write("Form!C3" => "Example Fabrication LLC"))
    cell_ids = [ X::BLANK, X::MULBLANK, X::LABELSST, X::SST, X::CONTINUE, X::BOUNDSHEET ]

    assert_equal was.reject { |id, _| cell_ids.include?(id) }, now.reject { |id, _| cell_ids.include?(id) }
    assert_equal was.count { |id, _| id == X::LABELSST } + 1, now.count { |id, _| id == X::LABELSST }
    total, unique = was.find { |id, _| id == X::SST }.last.unpack("VV")
    assert_equal [ total + 1, unique + 1 ], now.find { |id, _| id == X::SST }.last.unpack("VV")
  end

  test "[unit] a value in the middle of a run of blanks splits the run and keeps both sides" do
    after = X.new(X.new(xls_bytes).write("Form!D3" => "mid")).sheets[0]

    assert_equal "mid", after.text(2, 3)
    assert_equal [ true, true, true ], [ 2, 4, 5 ].map { |col| after[2, col].blank? && after[2, col].bottom }
  end

  test "[unit] a cell with no record of its own is inserted in order, with its row" do
    after = X.new(X.new(xls_bytes).write("Form!B30" => "new row", "Form!J1" => "new cell")).sheets[0]

    assert_equal [ "new row", "new cell" ], [ after.text(29, 1), after.text(0, 9) ]
    assert_equal "Example Supplier Set-Up Form", after.text(0, 0)
  end

  # The fixture with the three offset lookups Excel writes: EXTSST after the
  # strings (every sheet moves down by its size), INDEX and DBCELL in the last sheet.
  def with_lookups
    extsst = [ X::EXTSST, 2, 8 ].pack("vvv")
    sheets = 0
    stream = +"".b
    X.records(FormFill::Ole.new(xls_bytes).stream("Workbook")).each do |record|
      sheets += 1 if record.id == X::BOF
      data = record.id == X::BOUNDSHEET ? [ record.data.unpack1("V") + extsst.bytesize ].pack("V") + record.data.byteslice(4..) : record.data
      stream << extsst if record.id == X::EOF_ID && sheets == 1
      stream << [ record.id, data.bytesize ].pack("vv") << data
      stream << [ X::INDEX, 16, 0, 0, 1, 0 ].pack("vvVVVV") if record.id == X::BOF && sheets == 3
      stream << [ X::DBCELL, 4, 0 ].pack("vvV") if record.id == X::ROW && sheets == 3
    end
    FormFill::Ole.new(xls_bytes).replace("Workbook", stream).to_bytes
  end

  test "[unit] offset lookups from Excel are dropped, since the patch moves what they point at" do
    lookups = [ X::DBCELL, X::INDEX, X::EXTSST ]
    assert_equal lookups.sort, records(with_lookups).map(&:first).select { |id| lookups.include?(id) }.uniq.sort
    assert_equal "Payment terms:", X.new(with_lookups).sheets[1].text(0, 0), "the fixture itself reads"

    patched = X.new(with_lookups).write("Form!C3" => "kept", "Terms!B1" => "Net 30")
    assert_empty records(patched).map(&:first).select { |id| lookups.include?(id) }
    assert_equal [ "kept", "Net 30" ], [ X.new(patched).sheets[0].text(2, 2), X.new(patched).sheets[1].text(0, 1) ]
  end

  test "[unit] a file that is not a workbook is refused, never guessed at" do
    garbage = FormFill::Ole::MAGIC + ("\xFF".b * 1_000)

    assert_raises(FormFill::Unsupported) { FormFill::Document.new(garbage) }
    assert_raises(FormFill::Unsupported) { FormFill::Document.new("%PDF-1.7 not read yet") }
    assert_raises(FormFill::Unsupported) { FormFill::Document.new("plain text") }
    assert_raises(FormFill::Unsupported) { X.new(xls_bytes).write("Nowhere!A1" => "x") }
    assert_raises(FormFill::Unsupported) { X.new(xls_bytes).write("Form!A1" => "x" * 5_000) }
  end
end
