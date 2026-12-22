# frozen_string_literal: true

require "test_helper"
require_relative "../../support/books_fixtures"

# [integration] Books::Intake with its default text reader: real PDF bytes go
# through Books::PdfText (the pdf-reader gem) into HuntingtonParser. A PDF that
# is not a statement, or bytes that are not a PDF, are refused by name and
# nothing is recorded; neither raises out of the intake.
class BooksIntakePdfSeamTest < ActiveSupport::TestCase
  include BooksFixtures

  setup { @drive = FakeDrive.new(inbox: []) }

  def intake(files) = Books::Intake.new(books_entity(opened: "2026-12-01"), drive: @drive).call(files: files)

  test "a real PDF that is not a statement is read, then refused by the parser" do
    results = intake([ { "name" => "menu.pdf", "bytes" => BooksFixtures.minimal_pdf("Lunch Menu") } ])

    assert_equal "refused", results.first.status
    assert_match(/no statement period/, results.first.problems.join)
    assert_equal 0, BookStatement.count
    assert_empty @drive.files
  end

  test "bytes that are not a PDF are refused as unreadable" do
    results = intake([ { "name" => "junk.pdf", "bytes" => "not a pdf at all" } ])

    assert_equal "refused", results.first.status
    assert_match(/not a readable PDF/, results.first.problems.join)
    assert_equal 0, BookStatement.count
  end
end
