# frozen_string_literal: true

module MarketingKit
  # The Terms of Service template (task kit-agreement-and-terms-templates; Alex McRitchie 2026-11-28, from Commercial
  # Welding's "Terms of Service" Word file: "we need versions of these also"). One page and no cover: the brand's
  # terms drawn as the proposal's terms page, for work done on a work order without a proposal. It takes
  # terms_document.terms_of_service, else the proposal's terms, else [fields]. Built when the spec has a
  # terms_document section; its dark: true adds the Dark tone.
  class TermsTemplate < WordTemplate
    KIND = :terms

    def payload
      td = @spec.terms_document || {}
      frame({}).merge(
        kind: "terms",
        no_cover: true,
        motto: td[:motto]&.upcase || @spec.proposal[:motto]&.upcase,
        header: "TERMS OF SERVICE  [Revised #{td[:revised].presence || 'Month D, YYYY'}]",
        headings: { terms: ["Terms of service", td[:title].presence || "Terms and conditions"] },
        cover: { number: "" },
        terms: terms(td.fetch(:terms_of_service) { @spec.proposal[:terms_of_service] }) || PLACEHOLDER_TERMS
      )
    end
  end
end
