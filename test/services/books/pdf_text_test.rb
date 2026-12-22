# frozen_string_literal: true

require "test_helper"
require_relative "../../support/books_fixtures"

module Books
  # Books::PdfText runs the real pdf-reader gem, so a gem bump that changes text
  # extraction or its error classes shows here first.
  class PdfTextTest < ActiveSupport::TestCase
    test "reads each page's text and joins pages with a form feed" do
      text = PdfText.call(BooksFixtures.minimal_pdf("Statement Period", "Ending Balance"))

      pages = text.split("\f\n")
      assert_equal 2, pages.size
      assert_includes pages.first, "Statement Period"
      assert_includes pages.last, "Ending Balance"
    end

    test "raises PdfText::Error for bytes that are not a PDF" do
      error = assert_raises(PdfText::Error) { PdfText.call("not a pdf at all") }
      assert_match(/not a readable PDF/, error.message)
    end

  end
end
