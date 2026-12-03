# frozen_string_literal: true

require "test_helper"
require "digest"
require_relative "../support/marketing_kit_fixtures"

# [integration] MarketingKit::Publisher across its Drive boundary, against an
# in-memory Drive that answers the same queries: a first publish builds the
# whole Layout, a second changes nothing, a changed upload is replaced in place,
# an existing Google file is kept unless named, a new Google file is a copy of
# its upload (the template gallery's rule), the root is shared per person and per
# domain once, and a dry run writes nothing.
class MarketingKitPublisherTest < ActiveSupport::TestCase
  include MarketingKitFixtures

  # Holds files as a flat table and answers DriveClient's calls. Only the two
  # query shapes the publisher sends are understood; anything else fails loud.
  class FakeDrive
    Node = Struct.new(:id, :name, :mime_type, :parents, :body, :trashed, keyword_init: true) do
      def md5_checksum = mime_type.start_with?("application/vnd.google-apps") ? nil : Digest::MD5.hexdigest(body.to_s)
    end
    Perm = Struct.new(:type, :email_address, :domain, keyword_init: true)

    attr_reader :nodes, :writes, :perms
    attr_accessor :fail_copy

    def initialize
      @nodes = []
      @writes = []
      @perms = []
    end

    def paged(query:)
      if (m = query.match(/\A'(.+)' in parents and name = '(.+)' and trashed = false\z/))
        nodes.select { |n| !n.trashed && n.parents.include?(m[1]) && n.name == unq(m[2]) }
      elsif (m = query.match(/\A'(.+)' in parents and trashed = false\z/))
        nodes.select { |n| !n.trashed && n.parents.include?(m[1]) }
      elsif (m = query.match(/\Aname = '(.+)' and mimeType = '(.+)' and trashed = false\z/))
        nodes.select { |n| !n.trashed && n.name == unq(m[1]) && n.mime_type == m[2] }
      else
        raise "unexpected query #{query}"
      end
    end

    def files_create(name:, parents:, mime_type: nil, body: nil, content_type: nil)
      @writes << [:create, name]
      Node.new(id: "id#{nodes.size}", name: name, mime_type: mime_type || content_type, parents: parents, body: body).tap { |n| nodes << n }
    end

    def files_update(id, name: nil, body: nil, content_type: nil)
      node = nodes.find { |n| n.id == id }
      if name
        @writes << [:rename, id]
        node.name = name
      end
      return unless body

      @writes << [:update, id]
      node.body = body
    end

    def files_copy(id, name:, parents:)
      @writes << [:copy, id]
      raise Workspace::ApiRetry::Error, "files.copy failed" if @fail_copy
      source = nodes.find { |n| n.id == id }
      Node.new(id: "id#{nodes.size}", name: name, mime_type: source.mime_type, parents: parents, body: source.body).tap { |n| nodes << n }
    end

    def files_trash(id)
      @writes << [:trash, id]
      nodes.find { |n| n.id == id }.trashed = true
    end

    def permissions_list(_id) = Struct.new(:permissions).new(@perms)

    def permissions_create(_id, email:)
      @writes << [:share, email]
      @perms << Perm.new(type: "user", email_address: email)
    end

    def permissions_create_domain(_id, domain:)
      @writes << [:share_domain, domain]
      @perms << Perm.new(type: "domain", domain: domain)
    end

    def find(name) = nodes.select { |n| n.name == name }

    private

    def unq(s) = s.gsub("\\'", "'").gsub("\\\\", "\\")
  end

  def publish(spec, out, drive, **opts)
    MarketingKit::Publisher.new(spec, manifest: File.join(out, "manifest.json"), drive: drive, **opts).run
  end

  def with_built_kit
    load_kit do |spec|
      Dir.mktmpdir do |out|
        MarketingKit::Build.new(spec, out: out, pdf: false, office: false).run
        yield spec, out
      end
    end
  end

  test "a first publish builds the layout and every file; a second changes nothing" do
    with_built_kit do |spec, out|
      drive = FakeDrive.new
      first = publish(spec, out, drive)

      root = drive.find("Brand Kit: Ridgeline Fabrication").sole
      assert_equal root.id, first.root_id
      MarketingKit::Layout::FOLDERS.each do |path|
        assert drive.find(path.split("/").last).one? { |n| n.mime_type == MarketingKit::Publisher::FOLDER }, "folder #{path}"
      end
      start = drive.find("00 Start Here").sole
      assert_equal "application/vnd.google-apps.document", start.mime_type
      assert_equal [root.id], start.parents
      assert_equal 2, drive.find("RF_photo_shop-floor.jpg").size, "the master and its top-level copy"
      assert_equal [[:share, "owner@ridgeline.example"], [:share, "alex@mcritchie.studio"], [:share_domain, "ridgeline.example"],
                    [:share_domain, "mcritchie.studio"]],
                   drive.writes.select { |w| w.first.start_with?("share") }

      drive.writes.clear
      second = publish(spec, out, drive)
      assert_empty drive.writes, "nothing written on a re-run"
      assert_equal %i[kept same shared], second.counts.keys.sort
    end
  end

  test "a new Google file is uploaded, copied to its real name, and the upload trashed" do
    with_built_kit do |spec, out|
      drive = FakeDrive.new
      result = publish(spec, out, drive)

      upload = drive.find("#{MarketingKit::Publisher::UPLOAD_PREFIX}00 Start Here").sole
      start = drive.find("00 Start Here").sole
      assert upload.trashed, "the upload is trashed"
      refute start.trashed
      assert_equal [[:create, upload.name], [:copy, upload.id], [:trash, upload.id]],
                   drive.writes.select { |w| [upload.name, upload.id].include?(w.last) }, "upload, then copy, then trash"
      assert_equal [upload.parents, upload.mime_type, upload.body], [start.parents, start.mime_type, start.body]
      assert_equal start.id, result.results.find { |r| r.path == "00 Start Here" }.id, "the result names the copy"

      natives = drive.nodes.count { |n| n.mime_type.start_with?("application/vnd.google-apps.") && n.mime_type != MarketingKit::Publisher::FOLDER }
      assert_equal natives, 2 * drive.writes.count { |w| w.first == :copy }, "every Google file, and only those, is a copy of a trashed upload"
      assert_equal drive.writes.count { |w| w.first == :copy }, drive.writes.count { |w| w.first == :trash }
      photo = drive.find("RF_photo_shop-floor.jpg").first
      refute_includes drive.writes.map(&:last), photo.id, "an uploaded photo is never copied or trashed"
      assert_empty drive.find("#{MarketingKit::Publisher::UPLOAD_PREFIX}RF_photo_shop-floor.jpg")
    end
  end

  test "a failed copy still trashes the upload, so no stand-in is left live" do
    with_built_kit do |spec, out|
      drive = FakeDrive.new
      drive.fail_copy = true
      assert_raises(Workspace::ApiRetry::Error) { publish(spec, out, drive) }

      upload = drive.nodes.find { |n| n.name.start_with?(MarketingKit::Publisher::UPLOAD_PREFIX) }
      assert upload.trashed
      assert_equal [:trash, upload.id], drive.writes.last
    end
  end

  test "a replaced Google file is updated in place, never copied" do
    with_built_kit do |spec, out|
      drive = FakeDrive.new
      publish(spec, out, drive)
      drive.writes.clear

      publish(spec, out, drive, replace: ["00 Start Here"])
      assert_equal [[:update, drive.find("00 Start Here").sole.id]], drive.writes
    end
  end

  test "a domain already shared is skipped; a missing one is added" do
    with_built_kit do |spec, out|
      drive = FakeDrive.new
      drive.perms << FakeDrive::Perm.new(type: "domain", domain: "mcritchie.studio")
      result = publish(spec, out, drive)

      assert_equal [[:share_domain, "ridgeline.example"]], drive.writes.select { |w| w.first == :share_domain }
      assert_equal :shared, result.results.find { |r| r.path == "share mcritchie.studio" }.action
      assert_equal :share, result.results.find { |r| r.path == "share ridgeline.example" }.action
    end
  end

  test "a user permission does not count as the domain being shared" do
    with_built_kit do |spec, out|
      drive = FakeDrive.new
      drive.perms << FakeDrive::Perm.new(type: "user", email_address: "someone@mcritchie.studio")
      publish(spec, out, drive)
      assert_includes drive.writes, [:share_domain, "mcritchie.studio"]
    end
  end

  test "a dry run against an existing kit reports a new domain share without writing it" do
    with_built_kit do |spec, out|
      drive = FakeDrive.new
      publish(spec, out, drive)
      drive.perms.reject! { |p| p.domain == "ridgeline.example" }
      drive.writes.clear

      result = publish(spec, out, drive, dry_run: true)
      assert_empty drive.writes
      assert_equal :share, result.results.find { |r| r.path == "share ridgeline.example" }.action
      assert_equal :shared, result.results.find { |r| r.path == "share mcritchie.studio" }.action
    end
  end

  test "a changed upload is replaced in place, and a kept Google file only when named" do
    with_built_kit do |spec, out|
      drive = FakeDrive.new
      publish(spec, out, drive)
      File.write(spec.photo_path("weld-closeup.jpg"), "a better photo")
      drive.writes.clear

      publish(spec, out, drive)
      photo = drive.find("RF_photo_weld-closeup.jpg").sole
      assert_equal [[:update, photo.id]], drive.writes
      assert_equal "a better photo", photo.body

      drive.writes.clear
      publish(spec, out, drive, replace: ["Brand Guide"])
      assert_equal [[:update, drive.find("Brand Guide").sole.id]], drive.writes

      drive.writes.clear
      result = publish(spec, out, drive, replace: :all)
      assert_equal result.results.count { |r| r.action == :update }, drive.writes.size
      assert_operator drive.writes.size, :>=, 4, "every Doc is overwritten (the Proposal is an Office file, not built with office: false)"
    end
  end

  test "a dry run reports the whole kit and writes nothing" do
    with_built_kit do |spec, out|
      drive = FakeDrive.new
      result = publish(spec, out, drive, dry_run: true)
      assert_empty drive.writes
      assert_empty drive.nodes
      assert_nil result.root_id
      manifest = JSON.parse(File.read(File.join(out, "manifest.json")))
      assert_equal manifest.size + MarketingKit::Layout::FOLDERS.size + 1, result.counts[:create]
    end
  end

  test "a template under its old name is renamed in place, then kept" do
    with_built_kit do |spec, out|
      drive = FakeDrive.new
      publish(spec, out, drive)
      doc = drive.find("RF Doc Template").sole
      doc.name = "RF Template — General" # as published before the naming ruling
      drive.writes.clear

      dry = publish(spec, out, drive, dry_run: true)
      assert_equal "05 Templates/RF Template — General → RF Doc Template", dry.results.find { |r| r.action == :rename }&.path
      assert_empty drive.writes, "a dry run renames nothing"

      result = publish(spec, out, drive)
      assert_equal [[:rename, doc.id]], drive.writes, "renamed in place: no new file, no copy, no upload"
      assert_equal "RF Doc Template", doc.name
      assert_equal :kept, result.results.find { |r| r.path == "05 Templates/RF Doc Template" }.action
      assert_empty drive.find("RF Template — General")
    end
  end

  test "the template name rule and its legacy form" do
    assert_equal "MS Sheet Template", MarketingKit::Layout.template_name("MS", :sheet)
    assert_equal "MI Doc Template", MarketingKit::Layout.template_name("MI", :doc)
    assert_equal "CW Template — General", MarketingKit::Layout.legacy_template_name("CW Doc Template")
    assert_equal "TM Template — Slides", MarketingKit::Layout.legacy_template_name("TM Slides Template")
    assert_nil MarketingKit::Layout.legacy_template_name("00 Start Here")
  end

  test "two files of one name are reported, never guessed between" do
    with_built_kit do |spec, out|
      drive = FakeDrive.new
      publish(spec, out, drive)
      start = drive.find("00 Start Here").sole
      drive.nodes << FakeDrive::Node.new(id: "dupe", name: "00 Start Here", mime_type: start.mime_type, parents: start.parents)
      drive.writes.clear

      result = publish(spec, out, drive, replace: :all)
      assert_equal :ambiguous, result.results.find { |r| r.path == "00 Start Here" }.action
      refute_includes drive.writes, [:update, start.id]
    end
  end

  test "two kit folders of the same name stop the publish" do
    with_built_kit do |spec, out|
      drive = FakeDrive.new
      2.times { drive.files_create(name: spec.root_name, parents: [], mime_type: MarketingKit::Publisher::FOLDER) }
      error = assert_raises(MarketingKit::Error) { publish(spec, out, drive) }
      assert_match(/set drive.root_id/, error.message)
    end
  end

  # [integration] Versioned template names (task versioned-kit-template-names): a version bump renames the template
  # in place, so its link and gallery entry survive; a kit without template_versions keeps today's names.
  test "a template's version tag rides its name, and a version bump renames the same file in place" do
    edit = ->(d) { d["template_versions"] = { "doc" => "V1.0" } }
    bumped = ->(d) { d["template_versions"] = { "doc" => "V1.1" } }
    load_kit(edit: edit) do |spec|
      Dir.mktmpdir do |out|
        MarketingKit::Build.new(spec, out: out, pdf: false, office: false).run
        drive = FakeDrive.new
        publish(spec, out, drive)
        id = drive.find("V1.0 · RF Doc Template").sole.id
        with_kit(edit: bumped) do |path|
          spec2 = MarketingKit::Spec.load(path)
          Dir.mktmpdir do |out2|
            MarketingKit::Build.new(spec2, out: out2, pdf: false, office: false).run
            result = publish(spec2, out2, drive)
            assert_equal id, drive.find("V1.1 · RF Doc Template").sole.id, "the same file, renamed"
            assert_empty drive.find("V1.0 · RF Doc Template")
            assert(result.results.any? { |r| r.action == :rename && r.path.include?("V1.0 · RF Doc Template → V1.1 · RF Doc Template") })
          end
        end
      end
    end
  end

  # [integration] Version first (task kit-version-leads-template-names): a template still under the old suffix
  # form ("RF Doc Template · V1.0") is renamed in place to the prefix form, with no duplicate.
  test "a suffix-tagged template is renamed in place to the version-first name" do
    edit = ->(d) { d["template_versions"] = { "doc" => "V1.0" } }
    load_kit(edit: edit) do |spec|
      Dir.mktmpdir do |out|
        MarketingKit::Build.new(spec, out: out, pdf: false, office: false).run
        drive = FakeDrive.new
        publish(spec, out, drive)
        file = drive.find("V1.0 · RF Doc Template").sole
        file.name = "RF Doc Template · V1.0" # as the CW Drive held it before the ruling
        result = publish(spec, out, drive)
        assert_equal file.id, drive.find("V1.0 · RF Doc Template").sole.id, "the same file, renamed"
        assert_empty drive.find("RF Doc Template · V1.0")
        assert(result.results.any? { |r| r.action == :rename && r.path.include?("RF Doc Template · V1.0 → V1.0 · RF Doc Template") })
      end
    end
  end

  # [integration] Two old copies of one template (scout brief, task kit-version-leads-template-names): reported as
  # :ambiguous for a person to merge, never a third file uploaded beside them.
  test "two old versions of one template are reported, never joined by a third" do
    edit = ->(d) { d["template_versions"] = { "doc" => "V1.1" } }
    load_kit(edit: edit) do |spec|
      Dir.mktmpdir do |out|
        MarketingKit::Build.new(spec, out: out, pdf: false, office: false).run
        drive = FakeDrive.new
        publish(spec, out, drive)
        file = drive.find("V1.1 · RF Doc Template").sole
        file.name = "RF Doc Template · V1.0"
        drive.nodes << FakeDrive::Node.new(id: "older", name: "V0.9 · RF Doc Template", mime_type: file.mime_type, parents: file.parents)
        result = publish(spec, out, drive)
        assert_equal :ambiguous, result.results.find { |r| r.path.end_with?("V1.1 · RF Doc Template") }.action
        assert_empty drive.find("V1.1 · RF Doc Template"), "no third file"
      end
    end
  end

  test "an untagged template is renamed in place when its kit starts versioning" do
    with_built_kit do |spec, out|
      drive = FakeDrive.new
      publish(spec, out, drive)
      id = drive.find("RF Doc Template").sole.id
      with_kit(edit: ->(d) { d["template_versions"] = { "doc" => "V1.0" } }) do |path|
        spec2 = MarketingKit::Spec.load(path)
        Dir.mktmpdir do |out2|
          MarketingKit::Build.new(spec2, out: out2, pdf: false, office: false).run
          publish(spec2, out2, drive)
          assert_equal id, drive.find("V1.0 · RF Doc Template").sole.id
        end
      end
      drive.find("V1.0 · RF Doc Template").sole.name = "RF Template — General" # a pre-ruling name on a versioned kit
      with_kit(edit: ->(d) { d["template_versions"] = { "doc" => "V1.1" } }) do |path|
        Dir.mktmpdir do |out3|
          MarketingKit::Build.new(MarketingKit::Spec.load(path), out: out3, pdf: false, office: false).run
          publish(MarketingKit::Spec.load(path), out3, drive)
          assert_equal id, drive.find("V1.1 · RF Doc Template").sole.id, "the legacy name renames in place too"
        end
      end
    end
  end
end
