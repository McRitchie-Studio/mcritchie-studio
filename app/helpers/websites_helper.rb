# /websites helpers.
module WebsitesHelper
  # The inline custom properties a portfolio card paints its shade and text
  # with: the app's palette (BuildGallery.palette_for, #rrggbb only) or the
  # Studio shade, and the shade: the panel at PORTFOLIO_SHADE_ALPHA.
  def portfolio_card_style(example)
    palette = example.palette || BuildGallery::PORTFOLIO_SHADE
    colours = BuildGallery::PALETTE_KEYS.map { |key| "--pc-#{key}: #{palette.fetch(key)}" }
    red, green, blue = palette.fetch("panel").delete("#").scan(/../).map { |pair| pair.to_i(16) }
    (colours + [ "--pc-shade: rgb(#{red} #{green} #{blue} / #{BuildGallery::PORTFOLIO_SHADE_ALPHA})" ]).join("; ")
  end
end
