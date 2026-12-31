# frozen_string_literal: true

module MarketingKit
  # The Services Agreement template (task kit-agreement-and-terms-templates; Alex McRitchie 2026-11-28, from
  # Commercial Welding's "Services Agreement Template" Word file). Built when the spec has a services_agreement section
  # or says offering: services; its dark: true adds the Dark tone. Its schedule: is the table of services and their price.
  class ServicesAgreementTemplate < AgreementTemplate
    KIND = :agreement
    WORDS = {
      title: "Services Agreement", label: "Services agreement", schedule_title: "Services and fees",
      brand_role: "Service Provider", other_role: "Client",
      lead: "This Services Agreement (“Agreement”) is made [Month D, YYYY] between:",
      after: "Service Provider and Client are each a “Party” and, collectively, the “Parties.” " \
             "The Client hires the Service Provider to perform the Services under the terms below."
    }.freeze

    private

    def section = @spec.services_agreement || {}
    def words = WORDS
  end
end
