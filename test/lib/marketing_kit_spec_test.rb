# frozen_string_literal: true

require "test_helper"
require_relative "../support/marketing_kit_fixtures"

# [unit] MarketingKit::Spec — the worked example loads, and each kind of bad
# spec fails on load with a message naming what to fix, before any rendering.
class MarketingKitSpecTest < ActiveSupport::TestCase
  include MarketingKitFixtures

  test "the worked example loads with its colours, logos and photos" do
    load_kit do |spec|
      assert_equal "RF", spec.short
      assert_equal "#2F6B4F", spec.colour(:primary)
      assert_equal "#E8955A", spec.colour(:accent_on_dark)
      assert_equal "Brand Kit: Ridgeline Fabrication", spec.root_name
      assert File.file?(spec.logo_png(:full, :dark))
      assert_includes spec.logo_files.map(&:last), "RF_logo_full_light.svg"
      assert_equal "RF_photo_shop-floor.jpg", spec.photo_name("shop-floor.jpg")
    end
  end

  test "an optional colour falls back to the one it deepens" do
    load_kit(edit: ->(d) { d["palette"].reject! { |c| %w[accent_on_dark primary_deep].include?(c["key"]) } }) do |spec|
      assert_equal spec.colour(:accent), spec.colour(:accent_on_dark)
      assert_equal spec.colour(:primary), spec.colour(:primary_deep)
    end
  end

  test "title is optional: it falls back to primary, and a title key is taken as given" do
    load_kit do |spec|
      refute(spec.palette.any? { |c| c[:key] == "title" }, "the worked example sets no title")
      assert_equal "#2F6B4F", spec.colour(:title)
    end
    with_title = ->(d) { d["palette"] << { "key" => "title", "name" => "Forge", "hex" => "#c8661f", "role" => "Titles" } }
    load_kit(edit: with_title) do |spec|
      assert_equal "#C8661F", spec.colour(:title)
      assert_equal "#2F6B4F", spec.colour(:primary), "primary keeps its own colour for bars and tables"
    end
  end

  test "one swatch can carry two keys, and still counts each key once" do
    shared = ->(d) { d["palette"].find { |c| c["key"] == "accent" }["key"] = %w[accent title] }
    load_kit(edit: shared) do |spec|
      assert_equal "#C8702E", spec.colour(:title)
      assert_equal "#C8702E", spec.colour(:accent)
      assert_equal 6, spec.palette.size, "the copper swatch is shown once"
    end
    twice = ->(d) { d["palette"].find { |c| c["key"] == "accent" }["key"] = %w[accent primary] }
    with_kit(edit: twice) { |path| assert_match(/palette key used twice/, assert_raises(MarketingKit::Error) { MarketingKit::Spec.load(path) }.message) }
    unknown = ->(d) { d["palette"].find { |c| c["key"] == "accent" }["key"] = %w[accent headline] }
    with_kit(edit: unknown) { |path| assert_match(/unknown palette key headline/, assert_raises(MarketingKit::Error) { MarketingKit::Spec.load(path) }.message) }
  end

  test "a brand key names the /branding_kits brand, and the owner is drive.subject" do
    load_kit { |spec| assert_nil spec.logo_brand }
    load_kit(edit: ->(d) { d["brand"] = "welding_v2" }) do |spec|
      assert_equal "welding_v2", spec.logo_brand
      assert_equal "team@mcritchie.studio", spec.owner
    end
  end

  test "a photo slot left out uses the cover" do
    load_kit { |spec| assert_equal spec.photo_path("shop-floor.jpg"), spec.slot(:slide_quote) }
  end

  {
    "missing tagline" => [->(d) { d.delete("tagline") }, /missing tagline/],
    "bad short" => [->(d) { d["short"] = "R F" }, /short must be/],
    "no drive subject" => [->(d) { d["drive"].delete("subject") }, /drive.subject/],
    "bad hex" => [->(d) { d["palette"][0]["hex"] = "green" }, /#RRGGBB/],
    "no accent key" => [->(d) { d["palette"].reject! { |c| c["key"] == "accent" } }, /needs accent/],
    "unknown key" => [->(d) { d["palette"][5]["key"] = "secondary" }, /unknown palette key secondary/],
    "too many swatches" => [->(d) { d["palette"] += Array.new(3) { |i| { "name" => "X#{i}", "hex" => "#000000" } } }, /at most 8/],
    "unlisted favourite" => [->(d) { d["photos"]["favourites"] << "ghost.jpg" }, /not listed in photos.items: ghost.jpg/],
    "unknown slot" => [->(d) { d["photos"]["slots"]["hero"] = "shop-floor.jpg" }, /unknown photo slot hero/],
    "no cover slot" => [->(d) { d["photos"]["slots"].delete("cover") }, /slots.cover is required/],
    "brand not on /branding_kits" => [->(d) { d["brand"] = "nike" }, /brand nike is not a \/branding_kits brand/],
    "a share domain that is a URL" => [->(d) { d["drive"]["share_domains"] = ["https://example.com"] }, /plain domains .*https:\/\/example.com/],
    "a share domain that is an address" => [->(d) { d["drive"]["share_domains"] = ["owner@example.com"] }, /plain domains .*owner@example.com/],
    "share domains not a list" => [->(d) { d["drive"]["share_domains"] = "example.com" }, /share_domains must be a list/]
  }.each do |label, (edit, message)|
    test "refuses a spec with #{label}" do
      with_kit(edit: edit) do |path|
        error = assert_raises(MarketingKit::Error) { MarketingKit::Spec.load(path) }
        assert_match message, error.message
      end
    end
  end

  test "share_domains reads lowercased, and a spec without it shares with no domain" do
    load_kit(edit: ->(d) { d["drive"]["share_domains"] = ["Example.COM", "mcritchie.studio"] }) do |spec|
      assert_equal %w[example.com mcritchie.studio], spec.share_domains
    end
    load_kit(edit: ->(d) { d["drive"].delete("share_domains") }) { |spec| assert_empty spec.share_domains }
  end

  test "a root_name in the spec overrides the Brand Kit default" do
    load_kit(edit: ->(d) { d["drive"]["root_name"] = "Ridgeline Kit" }) { |spec| assert_equal "Ridgeline Kit", spec.root_name }
  end

  test "refuses a spec whose required logo file is missing" do
    with_kit(skip: ["horizontal_dark"]) do |path|
      error = assert_raises(MarketingKit::Error) { MarketingKit::Spec.load(path) }
      assert_match %r{missing logo files logos/png/horizontal_dark.png}, error.message
    end
  end

  test "refuses a path with no spec" do
    assert_raises(MarketingKit::Error) { MarketingKit::Spec.load("/nonexistent/kit.yml") }
  end

  test "every kit is shared with its Workspace admin and alex@mcritchie.studio, once each" do
    edit = ->(d) { d["drive"].merge!("subject" => "team@commercialwelding.llc", "share_with" => ["Alex@CommercialWelding.llc", "owner@ridgeline.example"]) }
    load_kit(edit: edit) do |spec|
      assert_equal %w[alex@commercialwelding.llc owner@ridgeline.example alex@mcritchie.studio], spec.share_with
    end
    load_kit(edit: ->(d) { d["drive"].delete("share_with") }) do |spec|
      assert_equal %w[alex@mcritchie.studio], spec.share_with, "a Studio-owned kit: its admin is alex@mcritchie.studio"
    end
  end

  # [unit] template_version (task versioned-kit-template-names): by key, a dark key over its kind's, nil without.
  test "template_version reads a template's tag, the dark key first, and nil when the spec sets none" do
    load_kit(edit: ->(d) { d["template_versions"] = { "proposal" => "V1.0", "proposal_dark" => "V1.1" } }) do |spec|
      assert_equal "V1.0", spec.template_version(:proposal)
      assert_equal "V1.1", spec.template_version(:proposal, dark: true)
      assert_nil spec.template_version(:sheet)
    end
    load_kit { |spec| assert_nil spec.template_version(:doc) }
    assert_equal "CW Proposal Template (Dark)", MarketingKit::Layout.untagged("CW Proposal Template (Dark) · V1.0")
    assert_equal "CW Doc Template", MarketingKit::Layout.untagged("CW Doc Template")
  end

  # [unit] Version first (Alex McRitchie 2026-12-02, task kit-version-leads-template-names): the version leads the
  # name so it shows when picking a template; untagged reads the new prefix form and the old suffix form alike.
  test "a tagged name puts the version first and untagged strips either form" do
    assert_equal "V2.4 · CW Doc Template", MarketingKit::Layout.tagged("CW Doc Template", "V2.4")
    assert_equal "CW Doc Template", MarketingKit::Layout.tagged("CW Doc Template", nil)
    assert_equal "CW Proposal Template (Dark)", MarketingKit::Layout.untagged("V1.2 · CW Proposal Template (Dark)")
    assert_equal "CW Proposal Template (Dark)", MarketingKit::Layout.untagged("CW Proposal Template (Dark) · V1.2")
    assert_equal "V2 Report Template", MarketingKit::Layout.untagged("V2 Report Template"), "a name that starts with V but has no tag"
  end
end
