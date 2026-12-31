# frozen_string_literal: true

# THE mcritchie-industries APP DRAWS EAST 49TH INDUSTRIAL (task east-49th-branding-kit; Alex McRitchie 2026-12-31). The
# app was rebranded on 2026-12-11 and serves east49th.com, so the kit it takes is East 49th's (config/logo_brands.yml
# east49), not McRitchie Industries'. CreateBrandKitApps linked it to `industries`.
#
# Adds the east49 link, Not applied (`bin/rails logos:applied` records an application). Removes the industries link only
# while nobody has recorded it applied: a recorded application is history, and stays. An app with no row is skipped.
# db/seeds/05_brand_kit_apps.rb gives a database built from schema.rb the same links.
class PointIndustriesAppAtEast49Kit < ActiveRecord::Migration[8.1]
  APP = "mcritchie-industries"

  class App < ActiveRecord::Base; self.table_name = "apps"; end
  class Link < ActiveRecord::Base; self.table_name = "brand_kit_apps"; end

  def up = move("industries", "east49")
  def down = move("east49", "industries")

  private

  def move(from, to)
    return say("skipped: no #{APP} app row") unless App.exists?(slug: APP)

    Link.find_or_create_by!(brand: to, app_slug: APP)
    Link.where(brand: from, app_slug: APP, used_at: nil).delete_all
  end
end
