# frozen_string_literal: true

module MarketingKit
  # The Services Agreement template (task kit-agreement-and-terms-templates; Alex McRitchie 2026-11-28, from
  # Commercial Welding's "Services Agreement Template" Word file). No cover: the title, the date and the two parties
  # (the brand's legal name and address; the client's as [fields]), the clauses drawn as the terms page draws them,
  # and a signature block for the client and for the brand. Built when the spec has a services_agreement section;
  # its dark: true adds the Dark tone. Its clauses take the terms shape (groups of [title, text]); none given leaves
  # [fields].
  class ServicesAgreementTemplate < WordTemplate
    KIND = :agreement

    def payload
      sa = @spec.services_agreement || {}
      frame({}).merge(
        kind: "agreement",
        no_cover: true,
        motto: sa[:motto]&.upcase || @spec.proposal[:motto]&.upcase,
        header: "SERVICES AGREEMENT  [Client name]",
        headings: { agreement: ["Services agreement", sa[:title].presence || "Services Agreement"] },
        cover: { number: "" },
        agreement: {
          lead: sa[:lead].presence || "This Services Agreement (“Agreement”) is made [Month D, YYYY] between:",
          parties: [["Service Provider", @spec.legal_name, @spec.contact[:address].presence || "[Mailing address]"],
                    ["Client", "[Client name]", "[Mailing address]"]],
          after: sa[:after].presence || "Service Provider and Client are each a “Party” and, collectively, the “Parties.” " \
                                        "The Client hires the Service Provider to perform the Services under the terms below.",
          closing: sa[:closing].presence || "The Parties agree to the terms above and have caused this Agreement to be signed " \
                                            "by their authorized officers.",
          signers: Array(sa[:signers]).map(&:to_s).presence || ["Client", @spec.legal_name]
        },
        clauses: terms(sa[:clauses]) || PLACEHOLDER_TERMS
      )
    end
  end
end
