# frozen_string_literal: true

require "test_helper"

module Books
  # Books::PdfText runs the real pdf-reader gem, so a gem bump that changes text
  # extraction or its error classes shows here first.
  class PdfTextTest < ActiveSupport::TestCase
    test "reads each page's text and joins pages with a form feed" do
      text = PdfText.call(minimal_pdf("Statement Period", "Ending Balance"))

      pages = text.split("\f\n")
      assert_equal 2, pages.size
      assert_includes pages.first, "Statement Period"
      assert_includes pages.last, "Ending Balance"
    end

    test "raises PdfText::Error for bytes that are not a PDF" do
      error = assert_raises(PdfText::Error) { PdfText.call("not a pdf at all") }
      assert_match(/not a readable PDF/, error.message)
    end

    private

    # A hand-built PDF, one Helvetica text line per page, with a correct xref.
    def minimal_pdf(*lines)
      page_ids = lines.each_index.map { |i| 4 + (i * 2) }
      objects = {
        1 => "<< /Type /Catalog /Pages 2 0 R >>",
        2 => "<< /Type /Pages /Kids [#{page_ids.map { |id| "#{id} 0 R" }.join(' ')}] /Count #{lines.size} >>",
        3 => "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"
      }
      lines.each_with_index do |line, i|
        stream = "BT /F1 12 Tf 72 720 Td (#{line}) Tj ET"
        objects[page_ids[i]] = "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] " \
                               "/Resources << /Font << /F1 3 0 R >> >> /Contents #{page_ids[i] + 1} 0 R >>"
        objects[page_ids[i] + 1] = "<< /Length #{stream.bytesize} >>\nstream\n#{stream}\nendstream"
      end

      pdf = +"%PDF-1.4\n"
      offsets = objects.keys.sort.map do |id|
        offset = pdf.bytesize
        pdf << "#{id} 0 obj\n#{objects[id]}\nendobj\n"
        offset
      end
      xref_at = pdf.bytesize
      pdf << "xref\n0 #{objects.size + 1}\n0000000000 65535 f \n"
      offsets.each { |offset| pdf << format("%010d 00000 n \n", offset) }
      pdf << "trailer\n<< /Size #{objects.size + 1} /Root 1 0 R >>\nstartxref\n#{xref_at}\n%%EOF\n"
      pdf
    end
  end
end
