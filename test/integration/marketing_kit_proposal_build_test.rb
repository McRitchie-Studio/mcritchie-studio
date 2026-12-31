# frozen_string_literal: true

require "test_helper"
require "zip"
require_relative "../support/marketing_kit_fixtures"

# [integration] MarketingKit::Build with Office on, across the Python boundary (task cw-proposal-page-layout): the
# Proposal is drawn as a Word file, filed in 05 Templates as kind "word", and the publisher sends it to Drive as a
# Word upload stored as a Google Doc. The Slides, Sheet and tracker writers are stubbed; the proposal runs for real.
class MarketingKitProposalBuildTest < ActiveSupport::TestCase
  include MarketingKitFixtures

  PNG = Base64.decode64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")

  test "a build files the Proposal as a Word file the publisher stores as a Google Doc" do
    with_kit do |path|
      dir = File.dirname(path)
      Dir.glob(File.join(dir, "{logos/png,photos}/*")).each { |f| File.binwrite(f, PNG) }
      spec = MarketingKit::Spec.load(path)

      MarketingKit::Office.stub(:new, proposal_only(spec)) do
        Dir.mktmpdir do |out|
          build = MarketingKit::Build.new(spec, out: out, pdf: false).run
          entry = build.entries.find { |e| e.name == "RF Proposal Template" }
          assert entry, "the Proposal template is in the manifest"
          assert_equal [MarketingKit::Layout::TEMPLATES, "word", "Template"], [entry.folder, entry.kind, entry.type]
          assert_equal ".docx", File.extname(entry.local)
          assert_equal "PK", File.binread(entry.local, 2), "a real Word (zip) file"

          refute build.entries.find { |e| e.name == "RF Proposal Template (Dark)" }, "no dark template unless the spec asks"

          stored, sent = MarketingKit::Publisher::NATIVE.fetch("word")
          assert_equal "application/vnd.google-apps.document", stored
          assert_equal MarketingKit::Build.mime(entry.local), sent
        end
      end
    end
  end

  test "a spec with proposal.dark also builds the dark template beside the light one" do
    with_kit(edit: ->(d) { d["proposal"]["dark"] = true }) do |path|
      dir = File.dirname(path)
      Dir.glob(File.join(dir, "{logos/png,photos}/*")).each { |f| File.binwrite(f, PNG) }
      spec = MarketingKit::Spec.load(path)
      MarketingKit::Office.stub(:new, proposal_only(spec)) do
        Dir.mktmpdir do |out|
          build = MarketingKit::Build.new(spec, out: out, pdf: false).run
          names = build.entries.select { |e| e.kind == "word" }.map(&:name)
          assert_equal ["RF Proposal Template", "RF Proposal Template (Dark)"], names
          dark = build.entries.find { |e| e.name == "RF Proposal Template (Dark)" }
          assert_includes Zip::File.open(dark.local) { |z| z.read("word/document.xml") }, "<w:background"
        end
      end
    end
  end

  test "a spec with process_standard, rate_sheet, services_agreement, terms_document, forms and general_template.dark builds them too" do
    edit = ->(d) {
      d["process_standard"] = { "dark" => true }; d["general_template"]["dark"] = true; d["rate_sheet"] = { "dark" => true }
      d["services_agreement"] = {}; d["terms_document"] = {}
      d["proposal"]["terms_of_service"] = { "items" => [["Payment", "Due on receipt."]] }
      d["forms"] = [{ "title" => "Material Procurement Form", "version" => "V1.0" },
                    { "title" => "Job Offer Letter", "heading" => false,
                      "blocks" => [{ "para" => "Dear [Name]:" }, { "pairs" => [["Position", "Welder"]] }, { "sign" => ["I accept:"], "labels" => %w[Name Date] }] }]
    }
    with_kit(edit: edit) do |path|
      Dir.glob(File.join(File.dirname(path), "{logos/png,photos}/*")).each { |f| File.binwrite(f, PNG) }
      spec = MarketingKit::Spec.load(path)
      MarketingKit::Office.stub(:new, proposal_only(spec)) do
        Dir.mktmpdir do |out|
          words = MarketingKit::Build.new(spec, out: out, pdf: false).run.entries.select { |e| e.kind == "word" }
          names = words.map(&:name)
          xml = ->(name) { Zip::File.open(words.find { |e| e.name == name }.local) { |z| z.read("word/document.xml") } }
          assert_includes xml.call("RF Terms of Service Template"), ">PAYMENT<", "the brand's terms reach the terms document"
          assert_includes xml.call("RF Services Agreement Template"), ">CLIENT<", "the agreement carries the client's signature block"
          assert_equal ["RF Proposal Template", "RF Process Standard Template", "RF Process Standard Template (Dark)",
                        "RF Rate Sheet Template", "RF Rate Sheet Template (Dark)",
                        "RF Services Agreement Template", "RF Terms of Service Template",
                        "V1.0 · RF Material Procurement Form Template", "RF Job Offer Letter Template", "RF Doc Template (Dark)"], names
          letter = xml.call("RF Job Offer Letter Template")
          ["Dear ", ">Position<", "I accept:"].each { |w| assert_includes letter, w, "the letter's blocks reach the built file" }
        end
      end
    end
  end

  # Task agreement-schedule-and-lease-templates: the offering decides which agreement a kit carries.
  test "offering: lease builds the Lease Agreement, both tones, and no Services Agreement" do
    edit = ->(d) { d["offering"] = "lease"; d["lease_agreement"] = { "dark" => true }; d["template_versions"] = { "lease" => "V1.0" } }
    with_kit(edit: edit) do |path|
      Dir.glob(File.join(File.dirname(path), "{logos/png,photos}/*")).each { |f| File.binwrite(f, PNG) }
      spec = MarketingKit::Spec.load(path)
      MarketingKit::Office.stub(:new, proposal_only(spec)) do
        Dir.mktmpdir do |out|
          words = MarketingKit::Build.new(spec, out: out, pdf: false).run.entries.select { |e| e.kind == "word" }
          assert_equal ["RF Proposal Template", "V1.0 · RF Lease Agreement Template", "V1.0 · RF Lease Agreement Template (Dark)"], words.map(&:name)
          xml = Zip::File.open(words[1].local) { |z| z.read("word/document.xml") }
          ["LANDLORD", "TENANT", ">KEY TERMS<", "Base rent"].each { |w| assert_includes xml, w }
        end
      end
    end
  end

  # Task kit-white-print-templates: under light_tone: print the light Doc is a Word file in the Dark Doc's lineage, under
  # the same name the HTML one had, so the publisher replaces it in place; a kit without the key keeps the HTML Doc.
  test "light_tone: print builds the light Doc as a Word file in place of the HTML one, tagged with the doc version" do
    edit = ->(d) { d["light_tone"] = "print"; d["general_template"]["dark"] = true; d["template_versions"] = { "doc" => "V2.0", "doc_dark" => "V1.2" } }
    with_kit(edit: edit) do |path|
      Dir.glob(File.join(File.dirname(path), "{logos/png,photos}/*")).each { |f| File.binwrite(f, PNG) }
      spec = MarketingKit::Spec.load(path)
      MarketingKit::Office.stub(:new, proposal_only(spec)) do
        Dir.mktmpdir do |out|
          entries = MarketingKit::Build.new(spec, out: out, pdf: false).run.entries
          docs = entries.select { |e| MarketingKit::Layout.untagged(e.name).start_with?("RF Doc Template") }
          assert_equal [["V2.0 · RF Doc Template", "word"], ["V1.2 · RF Doc Template (Dark)", "word"]], docs.map { |e| [e.name, e.kind] }
          light = Zip::File.open(docs.first.local) { |z| z.read("word/document.xml") }
          refute_includes light, 'behindDoc="1"', "the light Doc carries no photo"
        end
      end
    end
  end

  # Task kit-light-photo-band-covers: band builds the same Word Doc, with the cover's photo band its only photo.
  test "light_tone: band builds the light Doc as a Word file whose only photo is the cover band" do
    edit = ->(d) { d["light_tone"] = "band"; d["general_template"]["dark"] = true; d["template_versions"] = { "doc" => "V2.1", "doc_dark" => "V1.2" } }
    with_kit(edit: edit) do |path|
      Dir.glob(File.join(File.dirname(path), "{logos/png,photos}/*")).each { |f| File.binwrite(f, PNG) }
      spec = MarketingKit::Spec.load(path)
      MarketingKit::Office.stub(:new, proposal_only(spec)) do
        Dir.mktmpdir do |out|
          docs = MarketingKit::Build.new(spec, out: out, pdf: false).run.entries.select { |e| MarketingKit::Layout.untagged(e.name).start_with?("RF Doc Template") }
          assert_equal [["V2.1 · RF Doc Template", "word"], ["V1.2 · RF Doc Template (Dark)", "word"]], docs.map { |e| [e.name, e.kind] }
          light = Zip::File.open(docs.first.local) { |z| z.read("word/document.xml") }
          assert_equal 1, light.scan('behindDoc="1"').size, "the light Doc's one photo is the cover band"
        end
      end
    end
  end

  private

  # The real Office for the proposal; stand-ins for the Slides, Sheet and tracker writers.
  def proposal_only(spec)
    real = MarketingKit::Office.new(spec)
    Class.new do
      define_method(:slides_name) { "RF Slides Template" }
      %i[write_slides write_sheet].each { |m| define_method(m) { |p| File.write(p, "x") && p } }
      define_method(:write_tracker) { |_inventory, p| File.write(p, "x") && p }
      define_method(:write_proposal) { |p, tone: :light| real.write_proposal(p, tone: tone) }
      define_method(:write_document) { |p, template| real.write_document(p, template) }
    end.new
  end
end
