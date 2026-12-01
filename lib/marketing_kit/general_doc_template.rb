# frozen_string_literal: true

module MarketingKit
  # The general-purpose Doc in the proposal's look (task cw-process-standard-template; Alex McRitchie 2026-11-28: "a
  # general purpose docs template (dark mode)"): a photo cover with the title, a plain section, a section that opens
  # on a photo, and a closing with the contact line. Every word is a [field]. Built when the spec's general_template
  # sets dark: true, as "<SHORT> Doc Template (Dark)". Under light_tone: print it is also the light "<SHORT> Doc
  # Template" (task kit-white-print-templates), on white with no photos, in place of the HTML one (DocTemplates).
  class GeneralDocTemplate < WordTemplate
    KIND = :doc

    def payload
      g = @spec.general_template
      frame(cover: @spec.slot(:general_cover), about: @spec.slot(:general_band)).merge(
        kind: "general",
        motto: g[:motto]&.upcase || @spec.proposal[:motto]&.upcase,
        header: "[DOCUMENT TITLE]",
        focus: focus(g[:photo_focus], %i[cover about]),
        headings: { first: ["[Section label]", "[Section title]"],
                    second: ["[Section label]", "[Section title]", "[One line on what this section covers]"],
                    third: ["[Section label]", "[Closing title]"] },
        cover: { number: "", label: "[DOCUMENT TYPE]", title: "[Document title]", subtitle: "[A one-line subtitle]",
                 meta: [["PREPARED FOR", "[Name]"], ["DATE", "[Month D, YYYY]"], ["PREPARED BY", "[Your name]"], ["VERSION", "[1.0]"]] },
        general: {
          lead: ["[Start here. Lead with the outcome in a sentence or two: what happened, what it means for the reader, and what comes next.]"],
          body: "[Add detail in short paragraphs. One idea per paragraph; a subheading every few paragraphs.]",
          points: ["[A point]", "[A second point]", "[A third point]"],
          contact: [@spec.contact[:phone], @spec.contact[:email], @spec.contact[:website]].compact.join(" | ")
        }
      )
    end
  end
end
