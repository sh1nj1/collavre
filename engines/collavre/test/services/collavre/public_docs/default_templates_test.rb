require "test_helper"

module Collavre
  module PublicDocs
    class DefaultTemplatesTest < ActionDispatch::IntegrationTest
      setup do
        SystemSetting.where(key: "creatives_login_required").destroy_all
        DefaultTemplates.seed!
        @docs, @reading = %w[Docs Reading].map { |name| seeded.find { |row| row.description.include?(name) } }
      end

      def seeded
        Creative.where(user: Channel.bot_user).select { |row| row.creative_type == "template" }
      end

      test "seeds public Docs and Reading templates with their samples" do
        assert_equal 2, seeded.size
        [ @docs, @reading ].each do |template|
          assert_predicate template, :publicly_readable?
          assert SampleData.valid?(template.data["template_sample"])
        end
      end

      test "seeding again keeps edits, archived templates and the count" do
        @docs.update!(description: "Default")
        @reading.update!(archived_at: Time.current)
        assert_no_difference([ "Creative.count", "CreativeShare.count" ]) { DefaultTemplates.seed! }
        assert_includes @docs.reload.description, "Default"
        assert_not_nil @reading.reload.archived_at
      end

      test "the engine seeds include the templates" do
        assert_includes Engine.root.join("db/seeds.rb").read, "PublicDocs::DefaultTemplates.seed!"
      end

      test "another user finds, previews and links a seeded template" do
        sign_in_as users(:two), password: "password"
        get creatives_path(format: :json, search: "Reading", simple: true)
        assert_includes response.body, %("id":#{@reading.id})

        [ @docs, @reading ].each do |template|
          get creative_template_preview_path(template)
          assert_response :success
          assert_select "main h1", I18n.t("collavre.public_docs.preview.sample.pages").first[:title]
        end

        guide = Creative.create!(user: users(:two), description: "Guide", data: { context_ids: [ @reading.id ] })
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
