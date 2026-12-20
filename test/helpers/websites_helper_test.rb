# frozen_string_literal: true

require "test_helper"

# [unit] WebsitesHelper: a portfolio card's palette and shade.
class WebsitesHelperTest < ActionView::TestCase
  test "a card's style carries its palette and the shade at the measured alpha, else the Studio shade" do
    cyvasse = BuildGallery::Example.new(name: "Cyvasse", url: "https://cyvasse.xyz", palette: BuildGallery.palette_for("cyvasse"))
    plain = BuildGallery::Example.new(name: "Plain", url: "https://plain.mcritchie.studio", palette: nil)

    assert_includes portfolio_card_style(cyvasse), "--pc-name: #C08A2E"
    assert_includes portfolio_card_style(cyvasse), "--pc-shade: rgb(26 21 53 / #{BuildGallery::PORTFOLIO_SHADE_ALPHA})"
    assert_includes portfolio_card_style(plain), "--pc-name: #ffffff"
    assert_includes portfolio_card_style(plain), "--pc-shade: rgb(11 11 16 / #{BuildGallery::PORTFOLIO_SHADE_ALPHA})"
  end
end
