require "test_helper"

module Collavre
  module PublicDocs
    class DefaultTemplatesTest < ActionDispatch::IntegrationTest
      setup do
        SystemSetting.where(key: "creatives_login_required").destroy_all
        DefaultTemplates.seed!
        @docs = seeded.sole
      end

      def seeded
        Creative.where(user: Channel.bot_user).select { |row| row.creative_type == "template" }
      end

      test "seeds only public Docs with sample content" do
        assert_includes @docs.description, "Docs"
        assert_predicate @docs, :publicly_readable?
        assert SampleData.valid?(@docs.data["template_sample"])
      end

      test "Reading no longer selects a built-in layout" do
        @docs.description = "Reading"
        assert_nil TemplateSource.read(@docs) { true }
      end

      test "seeding again keeps edits, archived templates and the count" do
        @docs.update!(description: "Default")
        @docs.update!(archived_at: Time.current)
        assert_no_difference([ "Creative.count", "CreativeShare.count" ]) { DefaultTemplates.seed! }
        assert_includes @docs.reload.description, "Default"
        assert_not_nil @docs.reload.archived_at
      end

      test "the engine seeds include the Docs template" do
        assert_includes Engine.root.join("db/seeds.rb").read, "PublicDocs::DefaultTemplates.seed!"
      end

      test "another user finds, previews and links a seeded template" do
        sign_in_as users(:two), password: "password"
        get creatives_path(format: :json, search: "Docs", simple: true)
        assert_includes response.body, %("id":#{@docs.id})

        get creative_template_preview_path(@docs)
        assert_response :success
        assert_select "main h1", I18n.t("collavre.public_docs.preview.sample.pages").first[:title]

        guide = Creative.create!(user: users(:two), description: "Guide", data: { context_ids: [ @docs.id ] })
        page = Creative.create!(user: users(:two), parent: guide, description: "Start")
        Creative.create!(user: users(:two), parent: page, description: "Body")
        CreativeShare.create!(creative: guide, user: nil, permission: :read)
        sign_out
        get public_creative_path(public_id: page.ensure_public_id!, slug: page.public_slug)
        assert_select "main h1", "Start"
        assert_select "main section", "Body"
      end

      test "the metadata editor cannot drop the seed marker" do
        assert_includes Creative.reserved_metadata_keys, DefaultTemplates::KEY
      end
    end
  end
end
