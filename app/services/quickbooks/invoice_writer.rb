require "net/http"
require "uri"
require "json"

module Quickbooks
  # The hub's ONE write to QuickBooks: POST /invoice, which creates an Invoice.
  # It holds no update, no delete, no send and no payment call, and it refuses a
  # payload that names an existing invoice or asks QuickBooks to email or print
  # one. Quickbooks::Reader stays GET only; everything that decides what the
  # invoice says is Quickbooks::InvoiceCreation.
  #
  # Every create carries Intuit's `requestid`: Intuit answers a repeat of one it
  # has processed with the first answer, and makes nothing.
  #
  # The three ways it fails are three different facts:
  #   DuplicateNumber  (fault 6140) the invoice number is taken; nothing made
  #   Refused          any other 4xx; this call made nothing
  #   Uncertain        no answer, a 5xx, or an answer that cannot be read: the
  #                    invoice may exist
  class InvoiceWriter
    class Refused < OAuthClient::Error
      attr_reader :status

      def initialize(message, status: nil)
        @status = status
        super(message)
      end
    end
    class DuplicateNumber < Refused; end
    class Uncertain < OAuthClient::Error; end

    DUPLICATE_NUMBER = "6140".freeze
    # "Duplicate Request ID": Intuit holds this request, so an invoice may exist.
    DUPLICATE_REQUEST = "600".freeze

    # Seconds for the one POST. max_retries 0: Net::HTTP never repeats it by itself.
    TIMEOUTS = { open_timeout: 5, write_timeout: 5, read_timeout: 15, max_retries: 0 }.freeze

    class << self
      # Stand-in for the create: (url, access_token, payload) ->
      # [status, body, intuit_tid]. nil means Intuit itself. Set in tests and a
      # local demo only.
      attr_accessor :http
    end

    attr_reader :last_intuit_tid

    def initialize(token:, realm_id:, environment:)
      @token = token
      @url = "#{Reader::API_URLS.fetch(environment)}/v3/company/#{ERB::Util.url_encode(realm_id)}/invoice"
    end

    # The created Invoice as Intuit returned it.
    def create(payload, request_id:)
      guard!(payload)
      raise ArgumentError, "a create needs a request id" if request_id.blank?

      url = "#{@url}?#{URI.encode_www_form(minorversion: Reader::MINOR_VERSION, requestid: request_id)}"
      status, body, @last_intuit_tid = post(url, payload)
      json = JSON.parse(body.to_s) rescue {}
      json = {} unless json.is_a?(Hash)
      invoice = json["Invoice"]
      return invoice if status == 200 && invoice.is_a?(Hash) && invoice["Id"].present?

      raise failure(status, json)
    end

    private

    def guard!(payload)
      raise ArgumentError, "the writer only creates: a payload names no Id" if payload.keys.intersect?(%w[Id SyncToken sparse])
      return if payload.values_at("EmailStatus", "PrintStatus") == %w[NotSet NotSet]

      raise ArgumentError, "an invoice is created with EmailStatus and PrintStatus NotSet: the hub never sends one"
    end

    def failure(status, json)
      error = Array((json["Fault"] || json["fault"] || {}).then { _1["Error"] || _1["error"] }).first || {}
      detail = [ error["Message"] || error["message"], error["Detail"] || error["detail"] ].compact_blank.uniq.join(": ").presence || "no detail"
      message = "Intuit answered #{status}: #{detail}#{" (intuit_tid #{last_intuit_tid})" if last_intuit_tid.present?}"
      code = (error["code"] || error["Code"]).to_s
      return Uncertain.new(message) if code == DUPLICATE_REQUEST || !status.between?(400, 499) || status == 408

      (code == DUPLICATE_NUMBER ? DuplicateNumber : Refused).new(message, status:)
    end

    # [status, body, intuit_tid]. No answer at all is Uncertain.
    def post(url, payload)
      return self.class.http.call(url, @token, payload) if self.class.http

      uri = URI(url)
      request = Net::HTTP::Post.new(uri)
      request["Authorization"] = "Bearer #{@token}"
      request["Accept"] = "application/json"
      request["Content-Type"] = "application/json"
      request.body = JSON.generate(payload)
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, **TIMEOUTS) { _1.request(request) }
      [ response.code.to_i, response.body, response["intuit_tid"].presence ]
    rescue *OAuthClient::NETWORK_ERRORS, Net::WriteTimeout, EOFError, Net::HTTPBadResponse => e
      raise Uncertain, "Intuit's answer was lost: #{e.class}"
    end
  end
end
