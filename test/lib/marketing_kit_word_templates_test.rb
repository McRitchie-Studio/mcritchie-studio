# frozen_string_literal: true

require "test_helper"
require "zip"
require_relative "../support/marketing_kit_fixtures"

# [unit] The Word-file templates beside the proposal (task cw-process-standard-template): the Process Standard and the
# general Doc (Dark). Each payload carries its kind, cover words, details row and sections; the tone and the name come
# from WordTemplate; the spec may replace any process list.
class MarketingKitWordTemplatesTest < ActiveSupport::TestCase
  include MarketingKitFixtures

  test "the process standard payload carries its cover, header, headings and every section, as fields by default" do
    load_kit do |spec|
      t = MarketingKit::ProcessStandardTemplate.new(spec)
      p = t.payload
      assert_equal "RF Process Standard Template", t.name
      assert_equal "process", p[:kind]
      assert_equal "PROCESS STANDARD  [RF-PS-000]", p[:header]
      assert_equal ["PROCESS NO.", "OWNER", "EFFECTIVE", "REVISION"], p.dig(:cover, :meta).map(&:first)
      assert_equal %i[purpose roles safety materials procedure quality records revision], p[:headings].keys
      assert_equal 6, p.dig(:process, :steps).size
      assert_equal %w[Author Reviewer Approver], p.dig(:process, :approvers)
      assert(p.dig(:process, :ppe).all? { |x| x.start_with?("[") }, "the default PPE is fields to fill")
    end
  end

  test "the spec replaces a process list, and the dark tone darkens it under its own name" do
    edit = ->(d) { d["process_standard"] = { "ppe" => ["Welding helmet"], "number_format" => "RF-SOP-000", "dark" => true } }
    load_kit(edit: edit) do |spec|
      dark = MarketingKit::ProcessStandardTemplate.new(spec, tone: :dark)
      p = dark.payload
      assert_equal ["Welding helmet"], p.dig(:process, :ppe)
      assert_equal "PROCESS STANDARD  [RF-SOP-000]", p[:header]
      assert_equal "RF Process Standard Template (Dark)", dark.name
      assert_equal spec.colour(:dark), p[:page]
      assert_equal spec.logo_png(:horizontal, :dark), p.dig(:images, :logo)
      assert_raises(MarketingKit::Error) { MarketingKit::ProcessStandardTemplate.new(spec, tone: :sepia) }
    end
  end

  test "the general Doc (Dark) is every word a field, named as the kit's Doc template in the dark tone" do
    load_kit do |spec|
      t = MarketingKit::GeneralDocTemplate.new(spec, tone: :dark)
      p = t.payload
      assert_equal "RF Doc Template (Dark)", t.name
      assert_equal "general", p[:kind]
      assert_equal "[Document title]", p.dig(:cover, :title)
      assert_equal %i[first second third], p[:headings].keys
      assert_includes p.dig(:general, :contact), "ridgeline.example"
    end
  end

  test "the rate sheet is every rate a field by default, with no cover and the brand's terms" do
    terms = ->(d) { d["rate_sheet"] = {}; d["proposal"]["terms_of_service"] = { "items" => [["Payment", "Due on receipt."]] } }
    load_kit(edit: terms) do |spec|
      t = MarketingKit::RateSheetTemplate.new(spec)
      p = t.payload
      assert_equal "RF Rate Sheet Template", t.name
      assert_equal "rates", p[:kind]
      assert p[:no_cover]
      assert_equal "RATE SHEET  [Effective Month D, YYYY]", p[:header]
      assert_equal ["Rate sheet", "[Year] Rate Sheet"], p.dig(:headings, :rates)
      assert(p.dig(:rates, :sections).flat_map { |s| s[:rows].flatten }.all? { |v| v.include?("[") }, "every default rate is a field")
      assert_equal [["Payment", "Due on receipt."]], p.dig(:terms, :groups, 0, :items), "the proposal's terms by default"
    end
  end

  test "the spec's rates split at | into a rate and its small line, and its own terms win; dark: true names the Dark one" do
    edit = ->(d) {
      d["proposal"]["terms_of_service"] = { "items" => [["Payment", "Due on receipt."]] }
      d["rate_sheet"] = { "dark" => true, "title" => "2026 Rate Sheet", "effective" => "January 1, 2026",
                          "terms_of_service" => { "intro" => ["Work orders too."], "items" => [["Services", "As ordered."]] },
                          "sections" => [{ "title" => "Labor", "heads" => ["Service", "Hourly rate|Weekdays"],
                                           "rows" => [["Welding", "$130 | 10 hours a day"]], "notes" => ["Two-hour minimum."] }] }
    }
    load_kit(edit: edit) do |spec|
      dark = MarketingKit::RateSheetTemplate.new(spec, tone: :dark)
      p = dark.payload
      assert_equal "RF Rate Sheet Template (Dark)", dark.name
      assert_equal spec.colour(:dark), p[:page]
      s = p.dig(:rates, :sections).first
      assert_equal [["Service"], ["Hourly rate", "Weekdays"]], s[:heads]
      assert_equal [[["Welding"], ["$130", "10 hours a day"]]], s[:rows]
      assert_equal ["Two-hour minimum."], s[:notes]
      assert_equal "RATE SHEET  [Effective January 1, 2026]", p[:header]
      assert_equal ["Work orders too."], p.dig(:terms, :intro)
      assert_equal "Services", p.dig(:terms, :groups, 0, :items, 0, 0)
    end
  end

  test "the services agreement names the brand and leaves the client as fields; both sign by default" do
    load_kit(edit: ->(d) { d["services_agreement"] = {} }) do |spec|
      t = MarketingKit::ServicesAgreementTemplate.new(spec)
      p = t.payload
      assert_equal "RF Services Agreement Template", t.name
      assert_equal "agreement", p[:kind]
      assert p[:no_cover]
      provider, client = p.dig(:agreement, :parties)
      assert_equal ["Service Provider", spec.legal_name], provider.first(2)
      assert_equal ["Client", "[Client name]", "[Mailing address]"], client
      assert_equal ["Client", spec.legal_name], p.dig(:agreement, :signers)
      assert_equal MarketingKit::WordTemplate::PLACEHOLDER_TERMS, p[:clauses], "no clauses in the spec leaves fields"
    end
  end

  test "the agreement takes its clauses and signers from the spec, and dark: true names the Dark one" do
    edit = ->(d) {
      d["services_agreement"] = { "dark" => true, "signers" => ["Owner"],
                                  "clauses" => { "groups" => [{ "title" => "Payment", "items" => [["Taxes", "Provider pays."]] }] } }
    }
    load_kit(edit: edit) do |spec|
      dark = MarketingKit::ServicesAgreementTemplate.new(spec, tone: :dark)
      assert_equal "RF Services Agreement Template (Dark)", dark.name
      p = dark.payload
      assert_equal [{ title: "Payment", items: [["Taxes", "Provider pays."]] }], p.dig(:clauses, :groups)
      assert_equal ["Owner"], p.dig(:agreement, :signers)
      assert_equal spec.colour(:dark), p[:page]
    end
  end

  SCHEDULE = { "heads" => ["Service", "What it includes"], "rows" => [["Hosting", "Backups"]], "total" => ["Monthly fee", "$500 per month"] }.freeze

  test "an agreement carries a schedule only when its spec has one, and takes its own address and client" do
    load_kit(edit: ->(d) { d["services_agreement"] = {} }) do |spec|
      refute MarketingKit::ServicesAgreementTemplate.new(spec).payload[:agreement].key?(:schedule)
    end
    section = { "schedule" => SCHEDULE, "address" => "PMB 1", "client" => { "name" => "Acme LLC", "address" => "1 Main St" } }
    load_kit(edit: ->(d) { d["services_agreement"] = section }) do |spec|
      p = MarketingKit::ServicesAgreementTemplate.new(spec).payload
      assert_equal({ title: "Services and fees", heads: ["Service", "What it includes"], rows: [%w[Hosting Backups]],
                     total: ["Monthly fee", "$500 per month"] }, p.dig(:agreement, :schedule))
      assert_equal [["Service Provider", spec.legal_name, "PMB 1"], ["Client", "Acme LLC", "1 Main St"]], p.dig(:agreement, :parties)
      assert_equal "SERVICES AGREEMENT  Acme LLC", p[:header]
      assert_equal ["Acme LLC", spec.legal_name], p.dig(:agreement, :signers)
    end
  end

  test "the offering picks the agreement; a lease kit names the lease in its own guides" do
    load_kit { |spec| assert_equal [nil, nil, nil], [spec.offering, spec.services_agreement, spec.lease_agreement] }
    load_kit(edit: ->(d) { d["offering"] = "services" }) { |spec| assert_equal [{}, nil], [spec.services_agreement, spec.lease_agreement] }
    load_kit(edit: ->(d) { d["offering"] = "lease" }) do |spec|
      assert_nil spec.services_agreement
      t = MarketingKit::LeaseAgreementTemplate.new(spec)
      p = t.payload
      assert_equal "RF Lease Agreement Template", t.name
      assert_equal "RF Template — Lease Agreement", MarketingKit::Layout.legacy_template_name(t.name)
      assert_equal ["Landlord", "Tenant"], p.dig(:agreement, :parties).map(&:first)
      assert_equal ["Tenant", spec.legal_name], p.dig(:agreement, :signers)
      assert_equal "Key terms", p.dig(:agreement, :schedule, :title)
      refute_includes p.to_json, "Client", "a lease names a Tenant, in its placeholder clauses too"
      [MarketingKit::Guidelines.new(spec).html, MarketingKit::KitDocs.new(spec).start_here.html].each do |html|
        assert_includes html, "Lease Agreement"
        refute_includes html, "Services Agreement"
      end
    end
  end

  test "a bad offering, a conflicting section or a malformed schedule fails on load" do
    bad = {
      /offering is services or lease/ => ->(d) { d["offering"] = "rental" },
      /remove services_agreement/ => ->(d) { d["offering"] = "lease"; d["services_agreement"] = {} },
      /remove lease_agreement/ => ->(d) { d["offering"] = "services"; d["lease_agreement"] = {} },
      /schedule.rows must be/ => ->(d) { d["services_agreement"] = { "schedule" => { "rows" => [["Hosting"]] } } },
      /schedule.total must be a pair/ => ->(d) { d["lease_agreement"] = { "schedule" => SCHEDULE.merge("total" => "$500") } },
      /unknown schedule key price/ => ->(d) { d["services_agreement"] = { "schedule" => SCHEDULE.merge("price" => 1) } },
      /services_agreement must be a mapping/ => ->(d) { d["services_agreement"] = "yes" }
    }
    bad.each { |message, edit| assert_match message, assert_raises(MarketingKit::Error) { load_kit(edit: edit) { |_| nil } }.message }
  end

  test "the terms document takes its own terms, else the proposal's, else fields" do
    tos = { "items" => [["Payment", "Due on receipt."]] }
    load_kit(edit: ->(d) { d["terms_document"] = { "revised" => "January 1, 2026" } }) do |spec|
      p = MarketingKit::TermsTemplate.new(spec).payload
      assert_equal "RF Terms of Service Template", MarketingKit::TermsTemplate.new(spec).name
      assert_equal "TERMS OF SERVICE  [Revised January 1, 2026]", p[:header]
      assert_equal MarketingKit::WordTemplate::PLACEHOLDER_TERMS, p[:terms]
    end
    load_kit(edit: ->(d) { d["terms_document"] = {}; d["proposal"]["terms_of_service"] = tos }) do |spec|
      assert_equal "Payment", MarketingKit::TermsTemplate.new(spec).payload.dig(:terms, :groups, 0, :items, 0, 0)
    end
    own = ->(d) { d["proposal"]["terms_of_service"] = tos; d["terms_document"] = { "terms_of_service" => { "items" => [["Work orders", "Signed."]] } } }
    load_kit(edit: own) do |spec|
      assert_equal "Work orders", MarketingKit::TermsTemplate.new(spec).payload.dig(:terms, :groups, 0, :items, 0, 0)
    end
  end

  test "a form is named by its title and version; its fields split at | into a label and printed choices" do
    form = { title: "Material Procurement Form", version: "V1.0", fields: ["Supplier", "Material|☐ Carbon ☐ Stainless"],
             table: { heads: %w[Line Qty Verified], widths: [0.5, 0, 0.8], rows: 20 } }
    load_kit do |spec|
      t = MarketingKit::FormTemplate.new(spec, form)
      p = t.payload
      assert_equal "RF Material Procurement Form Template", t.name
      assert_equal "V1.0", t.version
      assert_equal "form", p[:kind]
      assert p[:no_cover]
      fields, table = p.dig(:form, :blocks)
      assert_equal [["Supplier"], ["Material", "☐ Carbon ☐ Stainless"]], fields[:fields], "the shorthand is a fields block, then a table"
      assert_equal 20, table[:rows]
      assert_equal "Verified", table[:check], "a last head named Verified is the check column"
      assert table[:numbered], "a first head named Line numbers the rows"
      assert_equal "RF Material Procurement Form Template (Dark)", MarketingKit::FormTemplate.new(spec, form, tone: :dark).name
      assert_raises(MarketingKit::Error) { MarketingKit::FormTemplate.new(spec, { fields: [] }) }
    end
  end

  test "the proposal takes its signers from the spec; none given leaves the drawer its client-only default" do
    load_kit(edit: ->(d) { d["proposal"]["signers"] = ["Client"] }) do |spec|
      assert_equal ["Client"], MarketingKit::ProposalTemplate.new(spec).payload.dig(:acceptance, :signers)
    end
    load_kit { |spec| assert_nil MarketingKit::ProposalTemplate.new(spec).payload.dig(:acceptance, :signers) }
  end
end

# [component] office.py draws the process standard and the general Doc through the shared document drawer: the
# page breaks, the running header's words, the procedure grid, and a client-only signature block on the proposal.
class MarketingKitWordTemplatesDocxTest < ActiveSupport::TestCase
  include MarketingKitFixtures

  PNG = Base64.decode64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")

  def drawn(edit: nil)
    with_kit(edit: edit) do |path|
      Dir.glob(File.join(File.dirname(path), "{logos/png,photos}/*")).each { |f| File.binwrite(f, PNG) }
      spec = MarketingKit::Spec.load(path)
      yield spec, MarketingKit::Office.new(spec), File.dirname(path)
    end
  end

  def xml(file) = Zip::File.open(file) { |z| z.read("word/document.xml").force_encoding("UTF-8") }

  test "the process standard has six pages, its header words and a numbered, checkable procedure" do
    drawn do |spec, office, dir|
      out = office.write_document(File.join(dir, "ps.docx"), MarketingKit::ProcessStandardTemplate.new(spec))
      doc = xml(out)
      assert_equal 5, doc.scan('w:type="page"').size, "cover, then five pages"
      %w[PURPOSE ROLES PROCEDURE QUALITY REVISION].each { |t| assert_includes doc, t }
      assert_equal 6, doc.scan("☐").size - MarketingKit::ProcessStandardTemplate::DEFAULTS[:ppe].size, "a check box per step"
      header = Zip::File.open(out) { |z| z.entries.map(&:name).grep(%r{\Aword/header\d*\.xml\z}).map { |n| z.read(n) }.join }
      assert_includes header, "PROCESS STANDARD"
    end
  end

  test "the general Doc (Dark) has a dark page and a photo opener" do
    drawn do |spec, office, dir|
      doc = xml(office.write_document(File.join(dir, "gd.docx"), MarketingKit::GeneralDocTemplate.new(spec, tone: :dark)))
      assert_includes doc, "<w:background"
      assert_equal 2, doc.scan('behindDoc="1"').size, "the cover and the second section open on a photo"
      assert_includes doc, "[Document title]"
    end
  end

  test "the rate sheet has no cover: its rates, then the terms on a page of their own" do
    edit = ->(d) {
      d["proposal"]["terms_of_service"] = { "items" => [["Payment", "Due on receipt."]], "closing" => "Thank you." }
      d["rate_sheet"] = { "sections" => [{ "title" => "Labor", "heads" => ["Service", "Rate|Weekdays"], "rows" => [["Welding", "$130|per hour"]],
                                           "notes" => ["Two-hour minimum."] }] }
    }
    drawn(edit: edit) do |spec, office, dir|
      out = office.write_document(File.join(dir, "rs.docx"), MarketingKit::RateSheetTemplate.new(spec))
      doc = xml(out)
      assert_equal 1, doc.scan('w:type="page"').size, "one break: the rates, then the terms"
      refute_includes doc, 'behindDoc="1"', "no cover photo"
      ["LABOR", ">Welding<", ">$130<", ">per hour<", "Two-hour minimum.", "TERMS OF SERVICE", ">PAYMENT<", ">Thank you.<"].each { |t| assert_includes doc, t }
      refute_includes doc, "w:titlePg", "the first page carries the running header"
    end
  end

  test "the services agreement draws the parties, the clauses kept whole, and both signature blocks" do
    edit = ->(d) { d["services_agreement"] = { "clauses" => { "groups" => [{ "title" => "General", "items" => [["Governing law", "Colorado."]] }] } } }
    drawn(edit: edit) do |spec, office, dir|
      doc = xml(office.write_document(File.join(dir, "sa.docx"), MarketingKit::ServicesAgreementTemplate.new(spec)))
      refute_includes doc, 'behindDoc="1"', "no cover photo"
      ["SERVICE PROVIDER", "[Client name]", ">GENERAL<", ">GOVERNING LAW<", ">CLIENT<", ">#{spec.legal_name.upcase}<", "Printed name"].each { |t| assert_includes doc, t }
      assert_includes doc, "<w:cantSplit/>", "a clause group never splits across pages"
    end
  end

  test "the schedule draws its heads, rows and total above the clauses" do
    edit = ->(d) { d["services_agreement"] = { "schedule" => MarketingKitWordTemplatesTest::SCHEDULE.merge("note" => "Extra work is quoted."), "address" => "PMB 1\nDenver" } }
    drawn(edit: edit) do |spec, office, dir|
      doc = xml(office.write_document(File.join(dir, "sa.docx"), MarketingKit::ServicesAgreementTemplate.new(spec)))
      found = [">PMB 1<", ">Denver<", ">SERVICES AND FEES<", ">WHAT IT INCLUDES<", ">Hosting<", ">$500 per month<", "Extra work is quoted.", "[TERM]"].map { |t| doc.index(t) }
      assert_equal found.compact.sort, found, "in reading order, and none missing"
      assert_match(/cantSplit/, doc[doc.rindex("<w:tbl>")..], "the signature block stays on one page")
    end
    drawn(edit: ->(d) { d["services_agreement"] = {} }) do |spec, office, dir|
      doc = xml(office.write_document(File.join(dir, "sa.docx"), MarketingKit::ServicesAgreementTemplate.new(spec)))
      refute_match(/cantSplit/, doc[doc.rindex("<w:tbl>")..], "with no schedule the signature block is drawn as before")
    end
  end

  test "the terms document is the terms page alone, with no break before it" do
    edit = ->(d) { d["terms_document"] = { "terms_of_service" => { "items" => [["Payment", "Due on receipt."]], "closing" => "Thank you." } } }
    drawn(edit: edit) do |spec, office, dir|
      doc = xml(office.write_document(File.join(dir, "tos.docx"), MarketingKit::TermsTemplate.new(spec)))
      assert_equal 0, doc.scan('w:type="page"').size
      ["TERMS OF SERVICE", ">PAYMENT<", ">Thank you.<"].each { |t| assert_includes doc, t }
    end
  end

  test "a form draws its boxes and a numbered, checkable table on one page" do
    drawn do |spec, office, dir|
      form = { title: "Material Procurement Form", fields: ["Supplier"], table: { heads: %w[Line Qty Verified], rows: 20 } }
      doc = xml(office.write_document(File.join(dir, "f.docx"), MarketingKit::FormTemplate.new(spec, form)))
      assert_equal 0, doc.scan('w:type="page"').size
      ["Material Procurement Form", ">SUPPLIER ", ">VERIFIED<", ">20<"].each { |t| assert_includes doc, t }
      assert_equal 20, doc.scan("☐").size, "a check box per line"
      assert_equal 21, doc.scan('w:hRule="exact"').size, "the field row and every line a fixed height, so 20 fit one page"
    end
  end

  test "a form's blocks draw in order: boxes, a prefilled table with its total, the total line, signature, then the terms" do
    form = { title: "Work Ticket", header: "WORK TICKET  [Job #]", blocks: [
      { fields: ["Company name", "Job #"] }, { box: "Description of work", note: "A [2]-hour minimum." },
      { table: { heads: ["Equipment", "Days", "Charge"], rows: 2, prefill: [["Welding rig|incl. fuel"]], total: "Total equipment" } },
      { total: "Work ticket total" }, { text: "By signing, the Client agrees." }, { sign: ["Client"] }, { page_break: true }, { terms: true }
    ] }
    edit = ->(d) { d["proposal"]["terms_of_service"] = { "items" => [["Payment", "Due on receipt."]] } }
    drawn(edit: edit) do |spec, office, dir|
      t = MarketingKit::FormTemplate.new(spec, form)
      assert_equal %w[fields box table total text sign page_break terms], t.payload.dig(:form, :blocks).map { |b| b[:type] }
      doc = xml(office.write_document(File.join(dir, "wt.docx"), t))
      assert_equal 1, doc.scan('w:type="page"').size, "the ticket, then the terms"
      ["DESCRIPTION OF WORK", ">Welding rig<", "incl. fuel", "TOTAL EQUIPMENT", "WORK TICKET TOTAL", "CLIENT SIGNATURE", ">PAYMENT<"].each { |w| assert_includes doc, w }
      assert_includes doc, "<w:gridSpan", "the total's label spans the empty columns"
    end
  end

  test "a letter is a form with no heading: date, address, pairs and a one-row acceptance line" do
    letter = { title: "Job Offer Letter", heading: false, blocks: [
      { para: "[Month D, YYYY]" }, { address: ["[Employee name]", "[City, State ZIP]"] },
      { pairs: [["Position", "[Welding tech]"], ["Pay", ["[$XX.00] an hour", "Paid on Fridays"]]] },
      { sign: ["I accept the offer of employment:"], labels: ["Print name", "Signature", "Date"] }
    ] }
    load_kit do |spec|
      p = MarketingKit::FormTemplate.new(spec, letter).payload
      refute p.dig(:form, :heading)
      assert_equal %w[para address pairs sign], p.dig(:form, :blocks).map { |b| b[:type] }
      assert_equal ["Pay", ["[$XX.00] an hour", "Paid on Fridays"]], p.dig(:form, :blocks, 2, :pairs, 1), "a value may be several lines"
      assert_equal ["Print name", "Signature", "Date"], p.dig(:form, :blocks, 3, :labels)
    end
    drawn do |spec, office, dir|
      doc = xml(office.write_document(File.join(dir, "offer.docx"), MarketingKit::FormTemplate.new(spec, letter)))
      refute_includes doc, ">Job Offer Letter<", "no title at the top of a letter"
      ["[Employee name]", ">Position<", "Paid on Fridays", "I accept the offer of employment:", "PRINT NAME", "SIGNATURE"].each { |w| assert_includes doc, w }
    end
  end

  test "a checklist puts a box before every item, two columns, kept on one page" do
    form = { title: "Termination Checklist", blocks: [{ checklist: "Termination items", note: "Return these first.", items: ["Truck keys", "Gas card", "Uniform"] }] }
    drawn do |spec, office, dir|
      doc = xml(office.write_document(File.join(dir, "tc.docx"), MarketingKit::FormTemplate.new(spec, form)))
      assert_equal 3, doc.scan("☐").size
      ["TERMINATION ITEMS", "Return these first.", ">Truck keys<", ">Uniform<", "<w:cantSplit/>"].each { |w| assert_includes doc, w }
    end
  end

  test "a form refuses a kind's name, a bad version, two kinds in a block and widths that miss the heads" do
    load_kit do |spec|
      payload_of = ->(f) { MarketingKit::FormTemplate.new(spec, f).payload }
      assert_raises(MarketingKit::Error) { MarketingKit::FormTemplate.new(spec, { title: "Proposal" }) }
      assert_raises(MarketingKit::Error) { MarketingKit::FormTemplate.new(spec, { title: "X", version: 1.0 }) }
      assert_raises(MarketingKit::Error) { payload_of.call({ title: "X", blocks: ["box"] }) }
      assert_raises(MarketingKit::Error) { payload_of.call({ title: "X", blocks: [{ box: "A", total: "B" }] }) }
      assert_raises(MarketingKit::Error) { payload_of.call({ title: "X", blocks: [{ table: { heads: %w[A B], widths: [1] } }] }) }
      assert_raises(MarketingKit::Error) { payload_of.call({ title: "X", blocks: [{ terms: true }] }) }
      assert_equal ["box"], payload_of.call({ title: "X", blocks: [{ box: "A" }, { page_break: false }, { terms: false }] })
        .dig(:form, :blocks).map { |b| b[:type] }, "page_break: false and terms: false draw nothing"
    end
  end

  test "a form block needs a known kind, and an empty field is one empty part" do
    load_kit do |spec|
      assert_raises(MarketingKit::Error) { MarketingKit::FormTemplate.new(spec, { title: "X", blocks: [{ widget: 1 }] }).payload }
      p = MarketingKit::FormTemplate.new(spec, { title: "X", blocks: [{ fields: ["", "Job #"] }] }).payload
      assert_equal [[""], ["Job #"]], p.dig(:form, :blocks, 0, :fields)
    end
  end

  test "a client-only proposal signs once, with the company line" do
    drawn(edit: ->(d) { d["proposal"]["signers"] = ["Client"] }) do |_spec, office, dir|
      doc = xml(office.write_proposal(File.join(dir, "p.docx")))
      assert_includes doc, ">CLIENT<"
      assert_includes doc, ">Company<"
      refute_includes doc, ">RIDGELINE FABRICATION<", "no second signer"
    end
  end
end
