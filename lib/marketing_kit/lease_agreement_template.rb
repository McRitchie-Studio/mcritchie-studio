# frozen_string_literal: true

module MarketingKit
  # The Lease Agreement template (task agreement-schedule-and-lease-templates; Alex McRitchie 2026-12-31: for East 49th
  # "its a lease agreement (instead of a service agreement)"). The brand is the landlord. Built when the spec has a
  # lease_agreement section or says offering: lease. Its schedule: is the lease's key terms; none given leaves [fields].
  class LeaseAgreementTemplate < AgreementTemplate
    KIND = :lease
    WORDS = {
      title: "Lease Agreement", label: "Lease agreement", schedule_title: "Key terms",
      brand_role: "Landlord", other_role: "Tenant",
      lead: "This Lease Agreement (“Agreement”) is made [Month D, YYYY] between:",
      after: "Landlord and Tenant are each a “Party” and, collectively, the “Parties.” " \
             "Landlord leases the Premises to Tenant under the terms below."
    }.freeze
    KEY_TERMS = { rows: [["Premises", "[Property address]"], ["Term", "[Start date] to [End date]"],
                         ["Base rent", "[$0,000] per month"], ["Security deposit", "[$0,000]"], ["Permitted use", "[Use]"]].freeze }.freeze

    private

    def section = @spec.lease_agreement || {}
    def words = WORDS
    def default_schedule = KEY_TERMS
    def placeholder_clauses = PLACEHOLDER_TERMS.merge(intro: ["[What these terms cover, and how the Tenant accepts them]"])
  end
end
