# frozen_string_literal: true

require "fileutils"
require "json"

module MarketingKit
  # Renders a whole kit into one local folder and writes manifest.json: every
  # file the kit carries, where it goes in Drive and what Drive should make of
  # it. Nothing here touches Drive; Publisher reads the manifest.
  #
  #   build = MarketingKit::Build.new(spec, out: "tmp/kit").run
  #   build.entries.map(&:name)  # => ["00 Start Here", "Brand Guide", …]
  class Build
    # kind: "doc" (HTML → Google Doc), "word" (docx → Google Doc), "sheet" (xlsx → Google Sheet),
    # "slides" (pptx → Google Slides) or "file" (uploaded as it is).
    Entry = Data.define(:local, :name, :folder, :kind, :type, :about)

    MIME = { ".svg" => "image/svg+xml", ".png" => "image/png", ".jpg" => "image/jpeg", ".jpeg" => "image/jpeg",
             ".pdf" => "application/pdf", ".yml" => "text/plain", ".yaml" => "text/plain", ".html" => "text/html",
             ".docx" => "application/vnd.openxmlformats-officedocument.wordprocessingml.document" }.freeze

    TRACKER = "Marketing Kit Tracker"

    attr_reader :spec, :out, :entries

    # pdf: false and office: false skip the two steps that need Chrome and
    # Python, so the rest renders anywhere (tests, CI).
    def initialize(spec, out:, pdf: true, office: true)
      @spec = spec
      @out = File.expand_path(out)
      @pdf = pdf
      @office = office
      @entries = []
    end

    def run
      FileUtils.mkdir_p(%w[docs templates guidelines].map { |d| File.join(out, d) })
      kit_docs
      templates
      guidelines
      logos
      photos
      source
      tracker
      File.write(File.join(out, "manifest.json"), JSON.pretty_generate(entries.map(&:to_h)))
      self
    end

    def self.mime(path) = MIME.fetch(File.extname(path).downcase) { raise Error, "no MIME type for #{path}" }

    private

    def add(local, name, folder, kind, type, about) = entries << Entry.new(local, name, folder, kind, type, about)

    # A template's name in Drive: "<version> · <name>" when the spec gives that template a version.
    def tagged(name, key, tone = :light) = Layout.tagged(name, spec.template_version(key, dark: tone == :dark))

    def write(dir, name, body) = File.join(out, dir, "#{name}.html").tap { |p| File.write(p, body) }

    def kit_docs
      KitDocs.new(spec).all.each do |doc|
        about = { "00 Start Here" => "Kit index and house rules", "Brand Guide" => "Logo, colour, type, photo and voice guide" }
        add(write("docs", doc.title, doc.html), doc.title, doc.folder, "doc", "Guide", about.fetch(doc.title, "Written for this brand"))
      end
    end

    def templates
      # Under light_tone: print or band the light Doc is a Word file in the Dark Doc's lineage (task kit-white-print-templates),
      # under the same name, so the publisher replaces the HTML one in place.
      word_doc = @office && spec.white_light?
      unless word_doc
        t = DocTemplates.new(spec)
        add(write("templates", t.general_name, t.general), tagged(t.general_name, :doc), Layout::TEMPLATES, "doc", "Template",
            "General branded document: logo, title, photo, sections, call-to-action button, footer. File, then Make a copy")
      end
      return unless @office

      o = Office.new(spec)
      tones = spec.proposal[:dark] ? %i[light dark] : %i[light]
      tones.each do |tone|
        pr = ProposalTemplate.new(spec, tone: tone)
        add(o.write_proposal(File.join(out, "templates", "#{pr.name}.docx"), tone: tone), tagged(pr.name, :proposal, tone), Layout::TEMPLATES, "word", "Template",
            "Customer proposal#{', dark (for screens; print the light one)' if tone == :dark}, one section per page: cover, about us, " \
            "details, investment, clients, why us, terms, signatures. Fill the [fields]")
      end
      if spec.process_standard
        (spec.process_standard[:dark] ? %i[light dark] : %i[light]).each do |tone|
          ps = ProcessStandardTemplate.new(spec, tone: tone)
          add(o.write_document(File.join(out, "templates", "#{ps.name}.docx"), ps), tagged(ps.name, :process, tone), Layout::TEMPLATES, "word", "Template",
              "Process standard#{', dark' if tone == :dark}: purpose, roles, safety and PPE, materials, the steps, quality, records, " \
              "revision and sign-off. Fill the [fields]")
        end
      end
      if spec.rate_sheet
        (spec.rate_sheet[:dark] ? %i[light dark] : %i[light]).each do |tone|
          rs = RateSheetTemplate.new(spec, tone: tone)
          add(o.write_document(File.join(out, "templates", "#{rs.name}.docx"), rs), tagged(rs.name, :rates, tone), Layout::TEMPLATES, "word", "Template",
              "Rate sheet#{', dark' if tone == :dark}: the rates on page one, the terms of service on page two. Update the rates and the effective date")
        end
      end
      { services_agreement: [ServicesAgreementTemplate, :agreement, "Services agreement%s: the parties, the clauses and a signature " \
                                                                       "block for each party. Fill the [fields]"],
        lease_agreement: [LeaseAgreementTemplate, :lease, "Lease agreement%s: the parties, the key terms, the clauses and a signature " \
                                                          "block for each party. Fill the [fields]"],
        terms_document: [TermsTemplate, :terms, "Terms of service%s, on one page, for work done on a work order. Update the revised date"] }
        .each do |key, (klass, kind, about)|
          section = spec.public_send(key) or next
          (section[:dark] ? %i[light dark] : %i[light]).each do |tone|
            t = klass.new(spec, tone: tone)
            add(o.write_document(File.join(out, "templates", "#{t.name}.docx"), t), tagged(t.name, kind, tone), Layout::TEMPLATES, "word",
                "Template", format(about, tone == :dark ? ", dark" : ""))
          end
        end
      form_names = spec.forms.map { |f| FormTemplate.new(spec, f).name }
      raise Error, "two forms share a name: #{form_names.tally.select { |_, n| n > 1 }.keys.join(', ')}" if form_names.uniq.size < form_names.size

      spec.forms.each do |form|
        (form[:dark] ? %i[light dark] : %i[light]).each do |tone|
          f = FormTemplate.new(spec, form, tone: tone)
          add(o.write_document(File.join(out, "templates", "#{f.name}.docx"), f), Layout.tagged(f.name, f.version),
              Layout::TEMPLATES, "word", "Template", "#{f.title}#{', dark' if tone == :dark}: #{f.about}")
        end
      end
      if word_doc
        gl = GeneralDocTemplate.new(spec)
        add(o.write_document(File.join(out, "templates", "#{gl.name}.docx"), gl), tagged(gl.name, :doc), Layout::TEMPLATES, "word", "Template",
            "General document, white for print: logo cover, sections and a closing. Fill the [fields]")
      end
      if spec.general_template[:dark]
        gd = GeneralDocTemplate.new(spec, tone: :dark)
        add(o.write_document(File.join(out, "templates", "#{gd.name}.docx"), gd), tagged(gd.name, :doc, :dark), Layout::TEMPLATES, "word", "Template",
            "General document, dark: photo cover, sections, a photo section and a closing. Fill the [fields]")
      end
      add(o.write_slides(File.join(out, "templates", "#{o.slides_name}.pptx")), tagged(o.slides_name, :slides), Layout::TEMPLATES, "slides", "Template",
          "12-slide branded deck. Duplicate the slides you need; right-click a photo, then Replace image")
      sheet = SheetTemplate.new(spec)
      add(o.write_sheet(File.join(out, "templates", "#{sheet.name}.xlsx")), tagged(sheet.name, :sheet), Layout::TEMPLATES, "sheet", "Template",
          "Branded spreadsheet: icon and title, variables, a three-section table head, frozen head and item column. File, then Make a copy")
    end

    def guidelines
      g = Guidelines.new(spec)
      html = write("guidelines", "guidelines", g.html)
      return unless @pdf

      add(ChromePdf.print(html, File.join(out, "guidelines", "#{g.title}.pdf")), "#{g.title}.pdf", Layout::ROOT, "file", "Guide",
          "Four-page quick reference: logos, colours, fonts, lines, photos, ideas")
    end

    def logos
      spec.logo_files.each do |path, name|
        folder = File.extname(path) == ".svg" ? Layout::LOGOS_SVG : Layout::LOGOS_PNG
        add(path, name, folder, "file", "Logo", File.basename(path, ".*").tr("_", " "))
      end
      spec.quick_grab_logos.each do |base|
        path = File.join(spec.logos_dir, "png", base)
        raise Error, "quick-grab logo #{base} is not in #{spec.logos_dir}/png" unless File.file?(path)

        add(path, "#{spec.short}_logo_#{base}", Layout::ROOT, "file", "Quick-grab", "Top-level copy of the master in #{Layout::LOGOS_PNG}")
      end
    end

    def photos
      spec.photos.each { |ph| add(spec.photo_path(ph[:file]), spec.photo_name(ph[:file]), Layout::PHOTOS, "file", "Photo", ph[:subject]) }
      spec.favourite_photos.each do |f|
        add(spec.photo_path(f), spec.photo_name(f), Layout::ROOT, "file", "Quick-grab", "Top-level copy of the master in #{Layout::PHOTOS}")
      end
    end

    def source
      return unless spec.path

      add(spec.path, "#{spec.short} Kit Spec.yml", Layout::SOURCE, "file", "Source", "The kit spec: rebuild the kit from it (marketing-kit SOP)")
      Array(spec.data[:docs]).each do |d|
        add(File.expand_path(d[:file], spec.root), File.basename(d[:file]), Layout::SOURCE, "file", "Source", "Source of #{d[:title]}")
      end
    end

    def tracker
      inventory = entries.map do |e|
        format = { "doc" => "Google Doc", "word" => "Google Doc", "sheet" => "Google Sheet", "slides" => "Google Slides" }.fetch(e.kind) { File.extname(e.local).delete(".").upcase }
        [e.type, e.folder.presence || "(root)", e.name, format, e.about, "Approved", spec.owner, spec.updated, ""]
      end
      inventory.unshift(["Guide", "(root)", TRACKER, "Google Sheet", "This tracker", "Approved", spec.owner, spec.updated, ""])
      path = File.join(out, "#{TRACKER}.xlsx")
      if @office
        Office.new(spec).write_tracker(inventory, path)
        entries.unshift(Entry.new(path, TRACKER, Layout::ROOT, "sheet", "Guide", "This tracker"))
      else
        File.write("#{path}.json", JSON.pretty_generate(Office.new(spec).tracker_payload(inventory)))
      end
    end
  end
end
