# frozen_string_literal: true

require "test_helper"
require Rails.root.join("db/migrate/20261231200000_point_industries_app_at_east49_kit.rb").to_s

# [db] PointIndustriesAppAtEast49Kit (task east-49th-branding-kit): the app's link moves from industries to east49,
# reversibly; a recorded application is kept; a database with no app row is left alone.
class PointIndustriesAppAtEast49KitMigrationTest < ActiveSupport::TestCase
  APP = "mcritchie-industries"

  def run_it(direction = :up) = ActiveRecord::Migration.suppress_messages { PointIndustriesAppAtEast49Kit.new.public_send(direction) }
  def links = BrandKitApp.where(app_slug: APP).order(:brand).pluck(:brand)

  test "moves a link nobody applied, twice is once, and down puts it back" do
    App.create!(slug: APP, name: "McRitchie Industries")
    BrandKitApp.create!(brand: "industries", app_slug: APP)
    2.times { run_it }
    assert_equal %w[east49], links
    assert_equal :not_applied, BrandKitApp.find_by!(brand: "east49").status
    run_it(:down)
    assert_equal %w[industries], links
  end

  test "keeps a recorded application beside the new link" do
    App.create!(slug: APP, name: "McRitchie Industries")
    BrandKitApp.create!(brand: "industries", app_slug: APP, used_at: Time.utc(2026, 11, 1), used_by: "steffon")
    run_it
    assert_equal %w[east49 industries], links
  end

  test "no app row: nothing is written" do
    assert_no_difference("BrandKitApp.count") { run_it }
  end
end
