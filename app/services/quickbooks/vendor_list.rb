module Quickbooks
  # The company's vendors, for a satellite's vendor table (commercial-welding
  # Vendor, seeded from it; GET /api/v1/quickbooks/vendors). Read only: one
  # Quickbooks::Reader SELECT. The website is Intuit's WebAddr, else the domain
  # of the vendor's email when it is not a mailbox provider's.
  class VendorList
    MAILBOX_DOMAINS = %w[gmail.com yahoo.com hotmail.com outlook.com aol.com icloud.com comcast.net msn.com live.com].freeze

    def initialize(reader)
      @reader = reader
    end

    def call
      @reader.query("select * from Vendor").map do |row|
        { "id" => row["Id"].to_s, "name" => row["DisplayName"].to_s, "company" => row["CompanyName"].presence,
          "website" => website(row), "active" => row["Active"] != false }
      end.sort_by { _1["name"].downcase }
    end

    private

    def website(row)
      web = row.dig("WebAddr", "URI").presence
      return web if web

      domain = row.dig("PrimaryEmailAddr", "Address").to_s.split("@", 2).last.to_s.downcase
      domain.present? && !MAILBOX_DOMAINS.include?(domain) ? "https://#{domain}" : nil
    end
  end
end
