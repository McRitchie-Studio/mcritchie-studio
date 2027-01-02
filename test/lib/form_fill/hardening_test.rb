require "test_helper"
require_relative "../../support/form_fill_fixtures"
require_relative "../../support/form_fill_stall_fixtures"
require FormFill::Plan::MAILBOX # the transcript tests name AgentMailbox; no other test need load it first

# [unit] The hardening the engine took before it sat behind a chat (epic
# cw-forms-chat, piece 7): the three file shapes that stalled the reader are
# refused inside a time and memory bound, the two owner-only gaps are closed,
# `--out` cannot overwrite a file the step reads, the plan run leaves no
# transcript, and a facts pack always has an audience.
class FormFillHardeningTest < ActiveSupport::TestCase
  include FormFillFixtures
  include FormFillStallFixtures

  # Seconds a refusal may take and megabytes the process may grow by. Unbounded,
  # each fixture below costs from several seconds to minutes, and from 250 MB to
  # gigabytes (measured on the reader as it shipped).
  SECONDS = 4
  MEGABYTES = 120

  def resident_megabytes = `ps -o rss= -p #{Process.pid}`.to_i / 1024.0

  # Runs the block, which must refuse; returns the refusal's message.
  def assert_refused_in_bounds
    GC.start
    before = resident_megabytes
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    error = assert_raises(FormFill::Unsupported) { yield }
    took = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
    grew = resident_megabytes - before

    assert_operator took, :<, SECONDS, "refused, but only after #{took.round(2)}s"
    assert_operator grew, :<, MEGABYTES, "refused, but only after the process grew by #{grew.round}MB"
    error.message
  end

  test "[unit] a Compound File whose streams share one sector chain is refused before the chain is read twice" do
    bytes = shared_chain_ole(streams: 900, data_bytes: 1024 * 1024) # unbounded: 900 copies of 1 MB
    GC.start

    assert_match(/share a sector/, assert_refused_in_bounds { FormFill::Document.new(bytes) })
  end

  test "[unit] a Compound File with more directory entries than a workbook holds is refused" do
    bytes = shared_chain_ole(streams: FormFill::Limits::MAX_STREAMS + 8, data_bytes: 4096)

    assert_match(/directory entries/, assert_refused_in_bounds { FormFill::Document.new(bytes) })
  end

  test "[unit] a run of empty id-0 records is read in one pass and refused, not rescanned at each record" do
    bytes = id_zero_xls(xls_bytes, zeros: 3 * 1024 * 1024) # unbounded: 750,000 scans of up to 3 MB

    assert_match(/more than #{FormFill::Limits::MAX_RECORDS} records/, assert_refused_in_bounds { FormFill::Document.new(bytes) })
  end

  test "[unit] zero padding after the last sheet is still not a record" do
    ole = FormFill::Ole.new(xls_bytes)
    stream = ole.stream("Workbook")
    padded = ole.replace("Workbook", stream + ("\0".b * 70_000)).to_bytes

    assert_equal FormFill::Xls.records(stream).size, FormFill::Xls.records(stream + ("\0".b * 70_000)).size
    assert_equal FormFill::Document.new(xls_bytes).fields, FormFill::Document.new(padded).fields
  end

  test "[unit] one merged range over a whole sheet is refused, in an .xls and in an .xlsx" do
    xls = huge_merge_xls(xls_bytes)
    xlsx = huge_merge_xlsx

    assert_match(/merges more cells than a form does/, assert_refused_in_bounds { FormFill::Document.new(xls).fields })
    assert_match(/merges more cells than a form does/, assert_refused_in_bounds { FormFill::Document.new(xlsx).fields })
  end

  test "[unit] merged ranges and cells are counted per sheet, and an ordinary form is far inside every bound" do
    sheet = FormFill::Grid::Sheet.new("Form")
    sheet.add_merge(0, 0, 9, 9)
    assert_equal [ 0, 0, 9, 9 ], sheet.merge_at(4, 4)
    assert_nil sheet.merge_at(10, 0)
    assert_raises(FormFill::Unsupported) { 3.times { |i| sheet.add_merge(100 + i * 300, 0, 399 + i * 300, 255) } }

    assert_operator FormFill::Document.new(xls_bytes).fields.size, :<, 50
    assert_operator FormFill::Document.new(xlsx_bytes).fields.size, :<, 50
  end

  test "[unit] a read that runs past its deadline is refused cleanly, and the deadline does not leak" do
    error = assert_raises(FormFill::Unsupported) do
      FormFill::Limits.guard(-1) { FormFill::Extract.bytes(xls_bytes, name: "form.xls") }
    end

    assert_match(/took too long to read/, error.message)
    assert_nil Thread.current[FormFill::Limits::KEY]
    assert_equal "xls", FormFill::Extract.bytes(xls_bytes, name: "form.xls")["format"], "the next read has its own deadline"
  end

  # ---- owner-only gaps ----

  SIGNATURE_BEHIND_ALIAS = "<w:p>#{FormFillFixtures.words('Authorized Signature: ')}<w:sdt><w:sdtPr><w:alias w:val=\"Vendor rep\"/>" \
                           "<w:tag w:val=\"Text7\"/><w:text/></w:sdtPr>#{FormFillFixtures::PLACEHOLDER}</w:sdt></w:p>".freeze

  test "[unit] a signature line behind a content-control alias is owner-only and is never filled" do
    bytes = docx_bytes(SIGNATURE_BEHIND_ALIAS + FormFillFixtures.para("Date: ________"))
    field = FormFill::Document.new(bytes).fields.find { |f| f["address"] == "sdt:1" }

    assert_equal [ "Vendor rep", "signature", "signature or initials" ], [ field["label"], field["kind"], field["owner_only"] ]
    assert_equal "Authorized Signature:", field["context"]["printed"], "the planner reads the printed words too"
    date = FormFill::Document.new(bytes).fields.find { |f| f["kind"] == "date" }
    assert_equal "date beside a signature", date["owner_only"]

    extraction = FormFill::Extract.bytes(bytes, name: "form.docx")
    reply = JSON.generate("fills" => [ { "address" => "sdt:1", "value" => "Example Fabrication LLC", "source" => "legal_name" } ])
    plan = FormFill::Plan.call(extraction: extraction, facts: facts_pack, runner: ->(_prompt) { reply })
    assert_empty plan["fills"]
    assert_match(/owner-only/, plan["refused"].sole["reason"])
  end

  test "[unit] an alias that names an ordinary field keeps it fillable" do
    bytes = docx_bytes("<w:p>#{FormFillFixtures.words('Supplier name: ')}<w:sdt><w:sdtPr><w:alias w:val=\"Vendor\"/><w:text/></w:sdtPr>" \
                       "#{FormFillFixtures::PLACEHOLDER}</w:sdt></w:p>")
    field = FormFill::Document.new(bytes).fields.sole

    assert_equal [ "Vendor", "text", nil ], [ field["label"], field["kind"], field["owner_only"] ]
  end

  test "[unit] an 'I agree' box is owner-only: by its question, by its option label, in Word and in a spreadsheet" do
    agree = "agreement or acknowledgement"
    assert_equal agree, FormFill::Classify.owner_only("I agree to the terms above")
    assert_equal agree, FormFill::Classify.owner_only("We accept the purchase terms")
    assert_equal agree, FormFill::Classify.owner_only("Supplier agrees to the Terms and Conditions")
    assert_equal agree, FormFill::Classify.owner_only("Acknowledgement")
    assert_nil FormFill::Classify.owner_only("Payment terms:"), "an ordinary field that says terms"
    assert_nil FormFill::Classify.owner_only("Agreement number")

    word = docx_bytes("<w:p>#{FormFillFixtures::CHECKBOX}#{FormFillFixtures.words(' I agree')}</w:p>")
    assert_equal agree, FormFill::Document.new(word).fields.sole["owner_only"]

    package = Axlsx::Package.new
    box = package.workbook.styles.add_style(border: { style: :thin, color: "000000" })
    package.workbook.add_worksheet(name: "Form") { |sheet| sheet.add_row [ nil, "I agree to the supplier code of conduct" ], style: [ box, nil ] }
    field = FormFill::Document.new(package.to_stream.read).fields.sole
    assert_equal [ "checkbox", agree ], [ field["kind"], field["owner_only"] ]

    reply = JSON.generate("fills" => [ { "address" => field["address"], "value" => "I agree to the supplier code of conduct", "source" => "legal_name" } ])
    extraction = { "fields" => [ field ], "text" => [], "sha256" => "x" }
    assert_empty FormFill::Plan.call(extraction: extraction, facts: facts_pack, runner: ->(_prompt) { reply })["fills"]
  end

  # ---- owner-only: every word about the field, not the label alone ----

  SIGNED = "signature or initials".freeze
  AGREED = "agreement or acknowledgement".freeze
  SWORN = "sworn or certified statement".freeze

  # Rows of a sheet: :l is a lined cell, :b a boxed one, nil an empty one.
  def sheet_fields(rows) = fields_by_address(sheet_bytes(rows))

  def sheet_bytes(rows)
    package = Axlsx::Package.new
    styles = package.workbook.styles
    line = styles.add_style(border: { style: :thin, color: "000000", edges: [ :bottom ] })
    box = styles.add_style(border: { style: :thin, color: "000000" })
    package.workbook.add_worksheet(name: "F") do |sheet|
      rows.each { |row| sheet.add_row(row.map { |c| c unless c.is_a?(Symbol) }, style: row.map { |c| { l: line, b: box }[c] }) }
    end
    package.to_stream.read
  end

  def fields_by_address(bytes) = FormFill::Document.new(bytes).fields.to_h { |f| [ f["address"], f ] }
  def para(text) = FormFillFixtures.para(text)
  def words(text) = FormFillFixtures.words(text)
  def table(*rows) = "<w:tbl>#{rows.map { |cells| "<w:tr>#{cells.map { |c| "<w:tc>#{c.empty? ? '<w:p/>' : para(c)}</w:tc>" }.join}</w:tr>" }.join}</w:tbl>"
  def control(name = nil) = "<w:sdt><w:sdtPr>#{"<w:alias w:val=\"#{name}\"/>" if name}<w:text/></w:sdtPr>#{FormFillFixtures::PLACEHOLDER}</w:sdt>"

  test "[unit] a signature caption under a blank makes it the owner's, and the date beside it too" do
    sheet = sheet_fields([ [ "By:", :l, "Date:", :l ], [ nil, "Authorized Signature" ], [], [], [ "Name:", :l ] ])
    assert_equal [ "signature", SIGNED ], sheet["F!B1"].values_at("kind", "owner_only")
    assert_equal "date beside a signature", sheet["F!D1"]["owner_only"]
    assert_nil sheet["F!B5"]["owner_only"]

    assert_equal SIGNED, sheet_fields([ [ "Company representative" ], [ :l ], [ "Signature" ] ])["F!A2"]["owner_only"]

    { para("By: __________") + para("Authorized Signature") => "blank:1.1",
      para("By: __________") + "<w:p/>" + para("(Authorized Signature of the Company Representative)") => "blank:1.1",
      para("By: __________ (signature)") => "blank:1.1",
      para("X ______") => "blank:1.1",
      table([ "Vendor representative", "Dated" ], [ "", "" ], [ "Signature", "Date" ]) => "cell:1.2.1",
      "<w:p>#{words('By: ')}#{control}</w:p>" + para("(Authorized Signature)") => "sdt:1",
      "<w:p>#{words('By: ')}#{control('Rep')}#{words(' (signature)')}</w:p>" => "sdt:1" }.each do |body, address|
      assert_equal [ "signature", SIGNED ], fields_by_address(docx_bytes(body))[address].values_at("kind", "owner_only"), body
    end
  end

  test "[unit] an answer typed in the chat cannot fill a line captioned as a signature" do
    extraction = FormFill::Extract.bytes(docx_bytes(para("By: __________") + para("Authorized Signature")), name: "form.docx")
    reply = JSON.generate("fills" => [ { "address" => "blank:1.1", "value" => "Alex McRitchie", "source" => "answer_1" } ])
    plan = FormFill::Plan.call(extraction: extraction, facts: facts_pack("answer_1" => "Alex McRitchie"), runner: ->(_prompt) { reply })

    assert_empty plan["fills"]
    assert_match(/owner-only/, plan["refused"].sole["reason"])
  end

  test "[unit] a label is read whole: words past the cut, and the statement over the boxes, still bind" do
    long = "By checking this box the applicant named above, for itself and its affiliates, agrees to the terms"
    assert_equal AGREED, sheet_fields([ [ :b, long ] ])["F!A1"]["owner_only"]
    assert_equal AGREED, fields_by_address(docx_bytes("<w:p>#{FormFillFixtures::CHECKBOX}#{words(" #{long}")}</w:p>"))["sdt:1"]["owner_only"]

    statement = "I agree to the terms and conditions of purchase."
    assert_equal AGREED, sheet_fields([ [ statement ], [ "Please select", :b, "Yes", :b, "No" ] ])["F!B2"]["owner_only"]
    assert_equal AGREED, fields_by_address(docx_bytes(para(statement) + "<w:p>#{words('Select: ')}#{FormFillFixtures::CHECKBOX}#{words(' Yes')}</w:p>"))["sdt:1"]["owner_only"]

    certificate = "#{'The applicant has reviewed every answer on each page of this application. ' * 5}We certify that it is true"
    assert_equal SWORN, sheet_fields([ [ certificate, :l ] ])["F!B1"]["owner_only"]
    assert_equal SWORN, fields_by_address(docx_bytes(para("#{certificate}: ______")))["blank:1.1"]["owner_only"]
  end

  test "[unit] the patterns name certifications, the undersigned and owners by share, and leave a certificate number alone" do
    [ "Certification:", "Print name of undersigned", "Notarized by", "Under penalty of law" ].each { |t| assert_equal SWORN, FormFill::Classify.owner_only(t), t }
    [ "Principal owners", "% owned", "Percentage of ownership", "Percent owned", "Small / disadvantaged business?" ].each do |text|
      assert_equal "ownership statement", FormFill::Classify.owner_only(text), text
    end
    [ "ISO certification number", "Certification No.", "Business phone", "Payment terms" ].each { |t| assert_nil FormFill::Classify.owner_only(t), t }
  end

  test "[unit] a By / Name / Title / Date block is a signature block with no word signature in it" do
    lines = fields_by_address(docx_bytes([ "Example Fabrication LLC", "By: ______", "Name: ______", "Title: ______", "Date: ______" ].map { |t| para(t) }.join))
    assert_equal [ SIGNED, nil, nil, "date beside a signature" ], lines.values.map { |f| f["owner_only"] }

    sheet = sheet_fields([ [ "By:", :l ], [ "Name:", :l ], [ "Title:", :l ], [ "Date:", :l ] ])
    assert_equal [ SIGNED, nil, nil, "date beside a signature" ], sheet.values.map { |f| f["owner_only"] }

    [ "Authorized signatory", "Sign", "Sign name:", "Accepted by:", "Approved by", "Authorized by", "Accepted and agreed" ].each do |text|
      assert FormFill::Classify.verdict([ text ]).first, text
    end
    [ "Shipped by", "Date established", "Name", "Title" ].each { |text| assert_not FormFill::Classify.verdict([ text ]).first, text }
  end

  test "[unit] an agreement binds its boxes past an empty line and past the first stacked box, in any party's words" do
    yes = "<w:p>#{FormFillFixtures::CHECKBOX}#{words(' Yes')}</w:p>"
    no = "<w:p>#{FormFillFixtures::CHECKBOX}#{words(' No')}</w:p>"
    spaced = fields_by_address(docx_bytes(para("I agree to the terms") + "<w:p/>" + yes))
    stacked = fields_by_address(docx_bytes(para("I agree to the terms") + yes + no))
    assert_equal [ AGREED ], spaced.values.map { |f| f["owner_only"] }
    assert_equal [ AGREED ], stacked.values.map { |f| f["owner_only"] }.uniq

    [ "I authorize a credit check", "Vendor accepts all purchase terms", "Vendor represents and warrants the above", "Applicant consents to a check" ].each do |text|
      assert_equal AGREED, FormFill::Classify.owner_only(text), text
    end
    [ "Certifications held", "Welding certifications (AWS)", "Certification type", "Company name" ].each { |t| assert_nil FormFill::Classify.owner_only(t), t }
  end

  test "[unit] a signature caption under the label column, and a signature heading over a bare blank, keep it for the owner" do
    assert_equal [ "signature", SIGNED ], sheet_fields([ [ "Vendor rep", :l ], [ "(Authorized Signature)" ] ])["F!B1"].values_at("kind", "owner_only")
    next_row = sheet_fields([ [ "Title:", :l ], [ "Signature:", :l ] ])
    assert_equal [ nil, SIGNED ], next_row.values.map { |f| f["owner_only"] }, "the next row's own label is not a caption"

    headed = fields_by_address(docx_bytes(para("SIGNATURE") + para("________") + para("Vendor")))
    assert_equal [ "signature", SIGNED ], headed["blank:2.1"].values_at("kind", "owner_only")
    spaced = fields_by_address(docx_bytes(para("SIGNATURE") + "<w:p/>" + para("________") + para("Vendor")))
    assert_equal [ SIGNED ], spaced.values.map { |f| f["owner_only"] }
    agreed = fields_by_address(docx_bytes(para("The supplier agrees to send invoices monthly.") + para("________") + para("Company name")))
    assert_equal [ nil ], agreed.values.map { |f| f["owner_only"] }
    assert_nil sheet_fields([ [ "Email", :l ], [ "Return the signed form to purchasing." ] ])["F!B1"]["owner_only"]
    block = fields_by_address(docx_bytes(para("________") + para("Signature") + para("________") + para("Printed name")))
    assert_equal [ SIGNED, nil ], block.values.map { |f| f["owner_only"] }, "a caption does not head the blank after it"
  end

  test "[unit] a signature heading over a Name line, and an Excel caption two rows down or ending in a full stop, keep the blank for the owner" do
    signed = ->(fields) { fields.values.map { |f| f["owner_only"] == SIGNED } }

    assert_equal [ true, true ], signed.(fields_by_address(docx_bytes(para("AUTHORIZED SIGNATURE") + para("Name: ______") + para("Title: ______"))))
    assert_equal [ true ], signed.(fields_by_address(docx_bytes(para("Signature") + "<w:p/>" + para("Name: ______"))))
    { "" => false, "<w:p/>" => true }.each do |gap, name| # right under a blank it is that blank's caption; a gap away it may head the next
      block = fields_by_address(docx_bytes(para("By: ______") + gap + para("Authorized Signature") + para("Name: ______")))
      assert_equal [ true, name ], signed.(block)
    end
    assert_equal [ false ], signed.(fields_by_address(docx_bytes(para("The signed form goes to purchasing.") + para("Name: ______"))))

    named = ->(text) { "<w:p>#{words(text)}#{control}</w:p>" }
    gap = "<w:p/>" # a field an empty line above the heading may own it too, so both are kept: the safe side
    { para("Title: ____") + gap + para("SIGNATURE") + para("________") + para("Vendor") => [ true, true ],
      para("Phone: ____") + gap + para("AUTHORIZED SIGNATURE") + para("Name: ______") => [ true, true ],
      named.("Phone: ") + gap + para("AUTHORIZED SIGNATURE") + named.("Name: ") => [ true, true ],
      para("Phone: ____") + gap + para("SIGNATURE") + gap + para("________") + para("Vendor") => [ true, true ],
      para("Vendor signature: ____") + gap + para("BUYER SIGNATURE") + para("________") + para("Buyer") => [ true, true ],
      named.("Phone: ") + para("SIGNATURE") + para("________") + para("Vendor") => [ true, true ],
      para("Phone: ____") + gap + para("AUTHORIZED SIGNATURE") + gap + para("Name: ______") => [ true, true ],
      para("Phone: ____") + para("SIGNATURE") + para("________") + para("Vendor") => [ true, true ],
      para("SIGNATURE") + table([ "Name", "" ], [ "Title", "" ]) => [ true, true ],
      para("VENDOR") + table([ "Name", "" ], [ "Title", "" ]) => [ false, false ],
      table([ "SIGNATURES" ], [ "Vendor", "", "Buyer", "" ], [ "Phone", "", "Phone", "" ]) => [ true, true, true, true ],
      table([ "Phone", "" ], [ "SIGNATURE" ], [ "Name", "" ], [ "Title", "" ]) => [ false, true, true ],
      table([ "By", "" ], [ "Authorized Signature" ], [ "Name", "" ]) => [ true, false ],
      table([ "SIGNATURE" ], [ "Name", "______" ]) => [ true ],
      para("SIGNATURES") + para("________    ________") + para("Vendor    Buyer") => [ true, true ] }.each do |body, expected|
      assert_equal expected, signed.(fields_by_address(docx_bytes(body))), body.gsub(/<[^>]+>/, " ").squeeze(" ")
    end
    names = [ "Vendor", "Buyer" ]
    { table([ "SIGNATURES" ], names, [ "", "" ]) => [ true, true ],
      para("SIGNATURES") + table(names, [ "", "" ]) => [ true, true ],
      table([ "SIGNATURES" ], names, [ "______", "______" ]) => [ true ], # the second has no label, so it is no field
      table([ "SIGNATURES" ], [ "Vendor", "Buyer", "Agent" ], [ "", "", "" ], [ "Phone", "", "" ]) => [ true, true, true, true ],
      para("Phone: ____") + para("SIGNATURES") + table(names, [ "", "" ]) => [ true, true, true ],
      para("By: ____") + para("Authorized Signature") + table([ "Name", "" ]) => [ true, false ],
      table([ "Item", "Qty", "Price" ], [ "", "", "" ]) => [ false, false, false ],
      para("Return the signed form to purchasing.") + table([ "Item", "Qty", "Price" ], [ "", "", "" ]) => [ false, false, false ],
      table([ "CONTACTS" ], names, [ "", "" ]) => [ false, false ],
      para("CONTACTS") + table(names, [ "", "" ]) => [ false, false ],
      table([ "SIGNATURE" ], [ "Name", "" ], [ "Title", "" ]) => [ true, true ] }.each do |body, expected|
      assert_equal expected, signed.(fields_by_address(docx_bytes(body))), body.gsub(/<[^>]+>/, " ").squeeze(" ")
    end
    { [ [ "SIGNATURES" ], names, [ :l, :l ] ] => [ true, true ],
      [ [ "SIGNATURES" ], [], names, [], [ :l, :l ] ] => [ true, true ],
      [ [ "Phone", :l ], [ "SIGNATURES" ], names, [ :l, :l ] ] => [ true, true, true ],
      [ [ "SIGNATURE" ], [ "Name", :l ], [ "Title", :l ] ] => [ true, true ],
      [ [ "SIGNATURE" ], [], [ "Vendor", :l, "Buyer", :l ], [ "Phone", :l ] ] => [ true, true, true ],
      [ [ "Email", :l ], [], [ "SIGNATURE" ], [ "Name", :l ] ] => [ true, true ],
      [ [ "By", :l ], [ "Authorized Signature" ], [ "Name", :l ] ] => [ true, false ],
      [ [ "CONTACTS" ], names, [ :l, :l ] ] => [ false, false ],
      [ [ "Return the signed form to purchasing." ], [ "Item", "Qty" ], [ :l, :l ] ] => [ false, false ] }.each do |rows, expected|
      assert_equal expected, signed.(sheet_fields(rows)), rows.inspect
    end
    boxes = "<w:tr>#{"<w:tc><w:p>#{control}</w:p></w:tc>" * 2}</w:tr></w:tbl>"
    assert_equal [ true, true ], signed.(fields_by_address(docx_bytes(table([ "SIGNATURES" ], names).sub("</w:tbl>", boxes))))

    wide = table([ "SIGNATURES" ], [ "" ] * 1_200, [ "Name", "" ] * 600)
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    FormFill::Document.new(docx_bytes(wide)).fields
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, SECONDS, "a heading is read once a row"
    in_cell = "<w:tbl><w:tr><w:tc>#{para('SIGNATURE')}</w:tc></w:tr><w:tr><w:tc>#{para('Name')}</w:tc><w:tc><w:p>#{control}</w:p></w:tc></w:tr></w:tbl>"
    assert_equal [ true ], signed.(fields_by_address(docx_bytes(in_cell)))
    [ [ "(Authorized Signature)" ], [ nil, "(Authorized Signature)" ] ].each do |caption|
      assert_equal [ true, false ], signed.(sheet_fields([ [ "Vendor rep", :l ], [], caption, [ "Title", :l ] ]))
    end

    assert_equal [ true, true ], signed.(fields_by_address(docx_bytes(para("SIGNATURE") + named.("Name: ") + named.("Title: "))))
    assert_equal [ true, false ], signed.(fields_by_address(docx_bytes(named.("By: ") + para("Authorized Signature") + named.("Name: "))))
    assert_equal [ true, true ], signed.(fields_by_address(docx_bytes(table([ "SIGNATURE" ], [ "Name", "" ], [ "Title", "" ]))))
    assert_equal [ false, false ], signed.(fields_by_address(docx_bytes(table([ "VENDOR" ], [ "Name", "" ], [ "Title", "" ]))))

    [ "Signature of Authorized Representative.", "To be signed by an officer", "Signed by" ].each { |t| assert FormFill::Classify.signature_caption?(t), t }
    [ "Please return the signed form to purchasing", "Attach a signed copy:", "Signed W-9 required" ].each { |t| assert_not FormFill::Classify.signature_caption?(t), t }
    assert_equal [ false, true ], signed.(sheet_fields([ [ "Email", :l ], [], [ "Signature" ], [ :l ] ])), "the heading of the next blank"

    assert_equal [ true ], signed.(sheet_fields([ [ "Vendor rep", :l ], [], [ "(Authorized Signature)" ] ]))
    assert_equal [ true ], signed.(sheet_fields([ [ "Vendor rep", :l ], [], [ nil, "Authorized Signature" ] ]))
    assert_equal [ true ], signed.(sheet_fields([ [ "Vendor rep", :l ], [ "Authorized Signature." ] ]))
    assert_equal [ false, true ], signed.(sheet_fields([ [ "Title:", :l ], [], [ "Signature:", :l ] ])), "the next field's label is not a caption"
    assert_equal [ false ], signed.(sheet_fields([ [ "Email", :l ], [], [ "Return the signed form to purchasing." ] ]))
  end

  test "[unit] everything to fill in under a signature heading, or in a Signature column, is the owner's, until the block ends" do
    signed = ->(fields) { fields.values.map { |f| f["owner_only"] == SIGNED } }
    names = [ "Vendor", "Buyer" ]
    gap = "<w:p/>"
    { para("SIGNATURES") + para("Vendor: ____") + para("Buyer: ____") => [ true, true ],
      para("SIGNATURES") + para("The parties agree as follows.") + table(names, [ "", "" ]) => [ true, true ],
      table([ "SIGNATURES", "" ], names, [ "", "" ]) => [ true, true, true ],
      table([ "SIGNATURES" ], names, [ "", "" ], [ "Agent", "Witness" ], [ "", "" ]) => [ true, true, true, true ],
      table([ "Vendor signature", "Buyer signature" ], [ "Acme", "Zeta" ], [ "", "" ]) => [ true, true ],
      table([ "Role", "Signature", "Phone" ], [ "Manager", "", "" ]) => [ true, false ],
      table([ "Vendor signature", "Buyer signature" ], [ "Name", "Name" ], [ "____", "" ]) => [ true, true ],
      para("Please sign") + para("Vendor: ____") => [ true ],
      table([ "Please sign below", "" ], [ "Signature" ], [ "Name", "" ]) => [ true, true ],
      para("SIGNATURES") + para("Vendor") + para("____") + gap + para("Buyer") + para("____") => [ true, true ],
      para("SIGNATURES") + para("By: ____") + gap + para("Zeta Co") + para("By: ____") + para("Name: ____") => [ true, true, true ],
      table([ "Signature", "" ], [ "CONTACTS" ], [ "Name", "Phone" ], [ "", "" ]) => [ true, false, false ],
      table([ "Role", "Signature" ], [ "Manager", "" ], [ "SAFETY" ], [ "Lead", "" ]) => [ true, true ],
      para("Must be completed and signed by an authorized officer.") + para("Company: ____") + para("Phone: ____") => [ true, false ],
      para("SIGNATURE") + para("Name: ____") + gap + para("SHIPPING") + para("Dock: ____") => [ true, false ],
      para("SIGNATURE") + para("Name: ____") * 12 + para("Dock: ____") => [ true ] * 12 + [ false ],
      para("Vendor Signature Form") + para("Please fill in every line.") + para("Company: ____") => [ false ] }.each do |body, expected|
      assert_equal expected, signed.(fields_by_address(docx_bytes(body))), body.gsub(/<[^>]+>/, " ").squeeze(" ")
    end
    { [ [ "SIGNATURES", :l ], names, [ :l, :l ] ] => [ true, true, true ],
      [ [ "SIGNATURES" ], [ "Vendor", :l ], [ "Buyer", :l ] ] => [ true, true ],
      [ [ "Role", "Signature", "Phone" ], [ "Manager", :l, :l ], [ "Owner", :l, :l ] ] => [ true, false, true, false ],
      [ [ "VENDOR SIGNATURE", nil, "BUYER SIGNATURE" ], [ "Name", :l, "Name", :l ] ] => [ true, true ],
      [ [ "Sign below" ], [ "Vendor", :l ] ] => [ true ],
      [ [ "SIGNATURES" ], [ "Vendor" ], [ :l ], [], [ "Buyer" ], [ :l ] ] => [ true, true ],
      [ [ "Role", "Signature" ], [ "Manager", :l ], [], [ "Owner", :l ] ] => [ true, true ],
      [ [ "SIGNATURES" ], [ "The parties agree." ], [ "Vendor", :l ] ] => [ true ],
      [ [ "SIGNATURE" ], [ "Name", :l ], [], [ "SHIPPING" ], [ "Dock", :l ] ] => [ true, false ] }.each do |rows, expected|
      assert_equal expected, signed.(sheet_fields(rows)), rows.inspect
    end
  end

  test "[unit] a control around a line or a cell, a header cell over two columns, and two signers in one cell are bound" do
    signed = ->(body) { fields_by_address(docx_bytes(body)).values.map { |f| f["owner_only"] == SIGNED } }
    around = ->(inner) { "<w:sdt><w:sdtPr><w:text/></w:sdtPr><w:sdtContent>#{inner}</w:sdtContent></w:sdt>" }
    cell = ->(text, span = 1) { "<w:tc><w:tcPr><w:gridSpan w:val=\"#{span}\"/></w:tcPr>#{text.empty? ? '<w:p/>' : para(text)}</w:tc>" }
    rows = ->(*list) { "<w:tbl>#{list.map { |cells| "<w:tr>#{cells}</w:tr>" }.join}</w:tbl>" }

    assert_equal [ true, true ], signed.(para("SIGNATURES") + para("Vendor") + around.(para("Click")) + para("Buyer") + around.(para("Click")))
    assert_equal [ false, true ], signed.(rows.(cell.("Role") + cell.("Name") + cell.("Signature"), cell.("Manager") + around.(cell.("Click")) * 2))
    assert_equal [ true ], signed.(rows.(cell.("Role", 2) + cell.("Signature"), cell.("Manager") + cell.("Dept") + cell.("")))
    assert_equal [ true, true ], signed.("<w:tbl><w:tr><w:tc>#{para('SIGNATURES')}#{para('Vendor: ____')}#{para('Buyer: ____')}</w:tc></w:tr></w:tbl>")
  end

  test "[unit] a sheet as wide as Excel allows stops at the deadline, however many rows it has" do
    rows = [ [ "Top", *Array.new(16_382), "x" ] ] + [ [ "Vendor" ], [ :l ] ] * 600
    document = FormFill::Document.new(sheet_bytes(rows))
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    assert_raises(FormFill::Unsupported) { FormFill::Limits.guard(1) { document.fields } }
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, SECONDS
  end

  test "[unit] a wide header row costs no memory per row under it" do
    header = "<w:tr>#{"<w:tc>#{para('Signature')}</w:tc>" * 400}</w:tr>"
    body = "<w:tbl>#{header}#{"<w:tr><w:tc>#{para('Manager')}</w:tc><w:tc><w:p/></w:tc></w:tr>" * 200}</w:tbl>"
    units = [ FormFill::SignatureBlocks::Unit.new(words: [ [ 0, 0, "Role" ] ] + (1..4_000).map { |c| [ c, c, "Signature" ] }, table: 1, columns: []) ] +
            Array.new(2_000) { FormFill::SignatureBlocks::Unit.new(words: [ [ 0, 0, "Manager" ] ], field: true, table: 1, columns: [ 1 ]) }
    bound = FormFill::SignatureBlocks.call(units)
    assert_equal [ 1 ], bound.drop(1).map(&:size).uniq, "a row keeps its own columns, not the header's"
    assert_equal 200, FormFill::Document.new(docx_bytes(body)).fields.size
  end

  test "[unit] a field keeps its own answerer: the question above, and the signature line below, do not spread" do
    sheet = sheet_fields([ [ "Minority owned?", :b, "Yes", :b, "No" ], [ "Need a 1099?", :b, "Yes", :b, "No" ] ])
    assert_equal [ "ownership statement", nil ], [ sheet["F!B1"]["owner_only"], sheet["F!B2"]["owner_only"] ]

    yes_no = "#{FormFillFixtures::CHECKBOX}#{words(' Yes ')}#{FormFillFixtures::CHECKBOX}#{words(' No')}"
    word = fields_by_address(docx_bytes("<w:p>#{words('Minority owned? ')}#{yes_no}</w:p><w:p>#{words('Need a 1099? ')}#{yes_no}</w:p>"))
    assert_equal [ "ownership statement", nil ], [ word["sdt:1"]["owner_only"], word["sdt:3"]["owner_only"] ]

    lines = fields_by_address(docx_bytes(para("Name: ______ Phone: ______") + para("Signature: ______")))
    assert_equal [ nil, nil, SIGNED ], lines.values_at("blank:1.1", "blank:1.2", "blank:2.1").map { |f| f["owner_only"] }
    prose = para("Name: ______") + para("The signature of an officer is needed on the last page of this packet, and a copy of it must be sent to the buyer before any order is placed.")
    assert_nil fields_by_address(docx_bytes(prose))["blank:1.1"]["owner_only"]
  end

  # ---- small files shaped to cost time or memory ----

  test "[unit] a Word line of many blanks is read in one pass, and one past the cap is refused" do
    # 20,000 blanks: one field and a long rule after it, then 4,000 fields, then 20,000.
    [ [ "Name #{'___ ' * 20_000}", 1 ], [ "Name ___ " * 4_000, 4_000 ] ].each do |text, count|
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      assert_equal count, FormFill::Document.new(docx_bytes(para(text))).fields.size
      assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, SECONDS
    end
    assert_match(/places to write/, assert_refused_in_bounds { FormFill::Document.new(docx_bytes(para("Name ___ " * 20_000))).fields })

    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    assert_equal 3_000, FormFill::Document.new(docx_bytes("<w:p>#{(words('Name ') + control) * 3_000}</w:p>")).fields.size
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, SECONDS, "3,000 controls on one line"
  end

  test "[unit] an XML part of millions of tags or attributes is refused before it is parsed" do
    tags = docx_bytes("<w:p/>" * 1_500_000)
    attributes = docx_bytes("<w:p #{(1..700_000).map { |i| "a#{i}=\"\"" }.join(' ')}/>")

    [ tags, attributes ].each { |bytes| assert_match(/far more than a form does/, assert_refused_in_bounds { FormFill::Document.new(bytes) }) }
  end

  test "[unit] a Compound File that lists one FAT sector twice is refused" do
    bytes = xls_bytes.b
    first = bytes.byteslice(76, 4)
    bytes[80, 4] = first
    bytes[44, 4] = [ 2 ].pack("V")

    assert_match(/FAT sector twice/, assert_refused_in_bounds { FormFill::Document.new(bytes) })
  end

  test "[unit] an empty document part is refused, not crashed on" do
    bytes = Zip::OutputStream.write_buffer(StringIO.new(+"".b)) { |out| out.put_next_entry("word/document.xml") }.string

    assert_raises(FormFill::Unsupported) { FormFill::Document.new(bytes) }
  end

  # ---- the command line ----

  def run_cli(*argv)
    out = StringIO.new
    err = StringIO.new
    [ FormFill::Cli.run(argv, out: out, err: err, plan_runner: ->(_prompt) { "{}" }), out.string, err.string ]
  end

  test "[unit] extract --out refuses to overwrite the form it reads, by path or by link" do
    Dir.mktmpdir do |dir|
      form = File.join(dir, "form.xls")
      File.binwrite(form, xls_bytes)
      link = File.join(dir, "link.json")
      File.symlink(form, link)

      [ form, File.join(dir, ".", "form.xls"), link ].each do |out|
        code, _stdout, stderr = run_cli("extract", form, "--out", out)
        assert_equal 1, code
        assert_match(/--out must not be form\.xls/, stderr)
      end
      assert_equal xls_bytes, File.binread(form), "the form is untouched"

      assert_equal 0, run_cli("extract", form, "--out", File.join(dir, "fields.json")).first
    end
  end

  test "[unit] plan --out refuses to overwrite the fields file or the facts pack" do
    Dir.mktmpdir do |dir|
      fields = File.join(dir, "fields.json")
      File.write(fields, JSON.generate(FormFill::Extract.bytes(xls_bytes, name: "form.xls")))
      pack = File.join(dir, "pack.yml")
      File.write(pack, { "applicant" => "Example Fabrication LLC", "facts" => [ { "key" => "legal_name", "value" => "Example Fabrication LLC" } ] }.to_yaml)

      [ fields, pack ].each do |out|
        code, _stdout, stderr = run_cli("plan", fields, "--facts", pack, "--out", out)
        assert_equal [ 1, true ], [ code, stderr.include?("--out must not be") ]
      end
      assert_equal 0, run_cli("plan", fields, "--facts", pack, "--out", File.join(dir, "plan.json")).first
    end
  end

  # ---- the plan run's transcript ----

  test "[unit] the plan run asks for no saved session, and deletes one a CLI wrote anyway" do
    assert_includes FormFill::Plan.claude_cmd, "--no-session-persistence"

    Dir.mktmpdir do |dir|
      home = File.join(dir, "claude-home")
      project = File.join(home, "projects", "-private-tmp")
      FileUtils.mkdir_p(project)
      session = "0f0e0d0c-1111-4222-8333-444455556666"
      script = File.join(dir, "fake-claude")
      # A CLI that ignores the flag: it saves the prompt (the facts pack) as a transcript.
      File.write(script, "#!/bin/sh\ncat > #{project}/#{session}.jsonl\n" \
                         "echo '{\"type\":\"result\",\"is_error\":false,\"result\":\"{}\",\"session_id\":\"#{session}\"}'\n")
      File.chmod(0o755, script)
      other = File.join(project, "another-session-0000.jsonl")
      File.write(other, "kept")

      FormFill::Plan.run_claude("FACTS legal_name Example Fabrication LLC", cmd: [ script ], claude_home: home)

      assert_not File.exist?(File.join(project, "#{session}.jsonl")), "the transcript holding the facts pack is gone"
      assert_equal "kept", File.read(other), "no other session's transcript is touched"
    end
  end

  test "[unit] forgetting a transcript takes a session id only, never a path" do
    Dir.mktmpdir do |home|
      FileUtils.mkdir_p(File.join(home, "projects", "p"))
      keep = File.join(home, "projects", "p", "keep.jsonl")
      File.write(keep, "x")

      assert_empty AgentMailbox::Transcript.forget("../p/keep", claude_home: home)
      assert_empty AgentMailbox::Transcript.forget("*", claude_home: home)
      assert_empty AgentMailbox::Transcript.forget(nil, claude_home: home)
      assert File.exist?(keep)
    end
  end

  # ---- the default audience ----

  test "[unit] a facts pack always has an audience: the office admin's unless another is named" do
    data = { "applicant" => "Example Fabrication LLC",
             "facts" => [ { "key" => "legal_name", "value" => "Example Fabrication LLC" },
                          { "key" => "loan_terms", "value" => "private", "audience" => [ "owner" ] } ] }

    assert_equal "office_admin", FormFill::FactsPack::DEFAULT_AUDIENCE
    assert_equal [ "office_admin", %w[legal_name] ], FormFill::FactsPack.new(data).then { |p| [ p.audience, p.facts.map(&:key) ] }
    assert_equal %w[legal_name], FormFill::FactsPack.new(data, audience: nil).facts.map(&:key), "nil is the default, not every fact"
    assert_equal %w[legal_name], FormFill::FactsPack.new(data, audience: " ").facts.map(&:key)
    assert_equal %w[loan_terms], FormFill::FactsPack.new(data, audience: "owner").facts.map(&:key)
  end
end
