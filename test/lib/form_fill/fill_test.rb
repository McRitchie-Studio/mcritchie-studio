require "test_helper"
require "tmpdir"
require_relative "../../support/form_fill_fixtures"

# [unit] FormFill::Fill: a COPY takes the plan's values; the original is never
# written, a plan is checked again against the file itself, and a fill that is
# refused leaves no copy behind.
class FormFillFillTest < ActiveSupport::TestCase
  include FormFillFixtures

  setup do
    @dir = Dir.mktmpdir("form-fill-test")
    @source = File.join(@dir, "supplier_form.xls")
    File.binwrite(@source, xls_bytes)
    @out = File.join(@dir, "supplier_form - FILLED.xls")
  end

  teardown { FileUtils.remove_entry(@dir) }

  def grid(path) = FormFill::Xls.new(File.binread(path)).sheets
  def call(plan, out: @out) = FormFill::Fill.call(source: @source, plan: plan, out: out)

  test "[unit] fill leaves the source byte-identical and writes only the planned cells" do
    before = [ File.binread(@source), File.mtime(@source) ]
    result = call(plan_of({ "Form!C3" => "Example Fabrication LLC", "Form!E8" => "No", "Form!H17" => "ap@example.test" }))

    assert_equal before, [ File.binread(@source), File.mtime(@source) ]
    assert_equal Digest::SHA256.hexdigest(before.first), result["source_sha256"]
    assert_equal({ "written" => 3, "verified" => true }, result.slice("written", "verified"))
    was, now = grid(@source)[0], grid(@out)[0]
    changed = (was.cells.keys | now.cells.keys).reject { |key| was.cells[key] == now.cells[key] }
    assert_equal({ [ 2, 2 ] => "Example Fabrication LLC", [ 7, 6 ] => "X", [ 16, 7 ] => "ap@example.test" },
                 changed.to_h { |key| [ key, now.cells[key].text ] })
    assert_equal [ @source, @out ].map { |p| File.basename(p) }.sort, Dir.children(@dir).sort, "no temp file is left"
  end

  test "[unit] the copy is never the original, by name, by link or by another format" do
    link = File.join(@dir, "link.xls")
    File.symlink(@source, link)
    before = File.binread(@source)

    [ @source, link, File.join(@dir, "copy.xlsx"), File.join(@dir, "missing", "copy.xls") ].each do |out|
      assert_raises(FormFill::Error) { call(plan_of({ "Form!C3" => "x" }), out: out) }
    end
    assert_equal before, File.binread(@source)
  end

  test "[unit] a plan edited by hand is checked again, and a refused fill writes nothing" do
    { "Form!A23" => /owner-only field \(signature/, "Form!F23" => /date beside a signature/,
      "Form!G9" => /ownership statement/, "Form!Q40" => /no field at this address/ }.each do |address, reason|
      error = assert_raises(FormFill::Refused) { call(plan_of({ "Form!C3" => "fine", address => "X" })) }
      assert_match reason, error.message
    end
    assert_raises(FormFill::Refused) { call(plan_of({ "Form!C3" => "y" * 501 })) }
    assert_raises(FormFill::Refused) { call(plan_of({ "Form!E8" => "Yes" }).tap { |p| p["fills"] << p["fills"].first }) }
    refute File.exist?(@out)
  end

  test "[unit] a plan made for another file is refused" do
    error = assert_raises(FormFill::Refused) { call(plan_of({ "Form!C3" => "x" }, sha: "0" * 64)) }

    assert_match(/made for another file/, error.message)
    assert call(plan_of({ "Form!C3" => "x" }, sha: Digest::SHA256.file(@source).hexdigest))["verified"]
  end

  test "[unit] xlsx and docx fill through the same door, read back from the copy" do
    { "form.xlsx" => [ xlsx_bytes, { "Form!C4" => "ap@example.test", "Form!C2" => "No" }, [ "Form!C4", "ap@example.test" ] ],
      "form.docx" => [ docx_bytes, { "sdt:2" => "00-0000000", "sdt:3" => "Yes", "blank:1.2" => "555-0100" }, [ "sdt:2", "00-0000000" ] ] }.each do |name, (bytes, fills, shown)|
      source = File.join(@dir, name)
      File.binwrite(source, bytes)
      out = File.join(@dir, "filled-#{name}")
      result = FormFill::Fill.call(source: source, plan: plan_of(fills), out: out)

      assert_equal fills.size, result["written"]
      assert_equal bytes, File.binread(source)
      assert FormFill::Document.open(out).shows?(*shown)
    end
  end
end
