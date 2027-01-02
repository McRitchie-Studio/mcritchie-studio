require "test_helper"
require "support/quickbooks_connect_fakes"

# [unit] Quickbooks::InvoiceWriter: the hub's one QuickBooks write. It POSTs an
# Invoice and nothing else, never one that QuickBooks would email or print, and
# it tells "nothing was made" apart from "it may have been made".
class Quickbooks::InvoiceWriterTest < ActiveSupport::TestCase
  include QuickbooksConnectFakes

  PAYLOAD = { "CustomerRef" => { "value" => "7017" }, "EmailStatus" => "NotSet", "PrintStatus" => "NotSet" }.freeze

  teardown { reset_quickbooks_connect }

  def writer = Quickbooks::InvoiceWriter.new(token: "a-page", realm_id: REALM, environment: "sandbox")

  def answer(status, body, tid = "1-tid") = Quickbooks::InvoiceWriter.http = ->(*) { [ status, JSON.generate(body), tid ] }

  def fault(code, message = "Refused", detail = nil) = { Fault: { Error: [ { Message: message, Detail: detail, code: code } ] } }

  test "[unit] create posts to the company's invoice endpoint with Intuit's requestid" do
    calls = []
    Quickbooks::InvoiceWriter.http = ->(*args) { calls << args; [ 200, JSON.generate(Invoice: { Id: "901" }), "1-tid" ] }
    w = writer

    assert_equal "901", w.create(PAYLOAD, request_id: "abc")["Id"]
    assert_equal [ [ "https://sandbox-quickbooks.api.intuit.com/v3/company/#{REALM}/invoice?minorversion=75&requestid=abc", "a-page", PAYLOAD ] ], calls
    assert_equal "1-tid", w.last_intuit_tid
  end

  test "[unit] the writer only creates: no update, delete, send or payment path" do
    assert_equal %i[create last_intuit_tid], Quickbooks::InvoiceWriter.public_instance_methods(false).sort
    code = File.readlines(Rails.root.join("app/services/quickbooks/invoice_writer.rb")).reject { _1.strip.start_with?("#") }.join
    assert_no_match(%r{operation=|/send|Net::HTTP::(Put|Patch|Delete|Get)|/payment|/charges}, code)
  end

  test "[unit] a payload that could email, print or touch an existing invoice is refused before Intuit is asked" do
    Quickbooks::InvoiceWriter.http = ->(*) { flunk "Intuit must not be asked" }
    [ PAYLOAD.merge("EmailStatus" => "NeedToSend"), PAYLOAD.merge("PrintStatus" => "NeedToPrint"), PAYLOAD.except("EmailStatus"),
      PAYLOAD.merge("Id" => "9"), PAYLOAD.merge("sparse" => true) ].each do |bad|
      assert_raises(ArgumentError) { writer.create(bad, request_id: "abc") }
    end
    assert_raises(ArgumentError) { writer.create(PAYLOAD, request_id: "") }
  end

  test "[unit] a 4xx is Refused, a taken number is DuplicateNumber, both with Intuit's words and tid" do
    answer(400, fault("2500", "Invalid Reference Id", "Item 9"))
    error = assert_raises(Quickbooks::InvoiceWriter::Refused) { writer.create(PAYLOAD, request_id: "abc") }
    assert_equal "Intuit answered 400: Invalid Reference Id: Item 9 (intuit_tid 1-tid)", error.message
    assert_equal 400, error.status

    answer(400, fault("6140", "Duplicate Document Number Error"))
    assert_raises(Quickbooks::InvoiceWriter::DuplicateNumber) { writer.create(PAYLOAD, request_id: "abc") }
  end

  test "[unit] a 5xx, an unreadable 200 and a request id Intuit already holds are Uncertain" do
    [ [ 503, {} ], [ 200, {} ], [ 400, fault("600", "Duplicate Request ID") ] ].each do |status, body|
      answer(status, body)
      assert_raises(Quickbooks::InvoiceWriter::Uncertain, "#{status} #{body}") { writer.create(PAYLOAD, request_id: "abc") }
    end
  end

  test "[unit] a lost answer on the wire is Uncertain, not a crash" do
    original = Net::HTTP.method(:start)
    [ Net::ReadTimeout, Net::WriteTimeout, Net::OpenTimeout ].each do |error|
      options = nil
      Net::HTTP.define_singleton_method(:start) { |*, **given| options = given; raise error }
      assert_raises(Quickbooks::InvoiceWriter::Uncertain, error.name) { writer.create(PAYLOAD, request_id: "abc") }
      assert_equal Quickbooks::InvoiceWriter::TIMEOUTS, options.except(:use_ssl)
    end
  ensure
    Net::HTTP.define_singleton_method(:start, original)
  end
end
