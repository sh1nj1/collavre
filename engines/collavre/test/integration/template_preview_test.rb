require "test_helper"

module Collavre
  class TemplatePreviewTest < ActionDispatch::IntegrationTest
    setup do
      SystemSetting.where(key: "creatives_login_required").destroy_all
      @user = users(:one)
      @template = block("Docs", kind: "template")
      sign_in_as @user, password: "password"
    end

    def block(description, parent = nil, **data)
      Creative.create!(user: @user, parent: parent, description: description, data: data)
    end

    def guide(**data)
      root = block("Guide", context_ids: [ @template.id ], **data)
      @page = block("Start", root)
      block("<p>Real body</p>", block("Account", @page))
      @last = block("Last", root)
      perform_enqueued_jobs { CreativeShare.create!(creative: root, user: nil, permission: :read) }
      root
    end

    def copy(key, **options) = I18n.t("collavre.public_docs.preview.#{key}", **options)

    def custom(source)
      @template.update!(description: "<pre><code>#{ERB::Util.html_escape(source)}</code></pre>")
    end

    test "a template no guide uses renders sample pages that link to each other" do
      get creative_template_preview_path(@template)
      assert_response :success
      assert_equal "no-store", response.headers["Cache-Control"][/no-store/]
      assert_select "body[data-preview]"
      assert_select "main h1", copy("sample.pages").first
      assert_select ".toc a", count: copy("sample.sections").size
      assert_select "main section p", text: copy("sample.text")
      assert_select ".entry a[href=?]", creative_template_preview_path(@template, page: 2)
      get creative_template_preview_path(@template, page: 0)
      assert_select "main h1", copy("sample.title")
      assert_select ".directory a", count: copy("sample.pages").size
      get creative_template_preview_path(@template, page: "99")
      assert_select "main h1", copy("sample.pages").first
    end

    test "a public guide using the template is shown as anonymous readers see it" do
      root = guide
      denied = block("Hidden", root)
      CreativeShare.create!(creative: denied, user: nil, permission: :no_access)
      get creative_template_preview_path(@template)
      assert_select "main h1", "Start"
      assert_select "main p", "Real body"
      assert_no_match "Hidden", response.body
      assert_select ".entry a[href=?]", creative_template_preview_path(@template, page: @last.id)
      get creative_template_preview_path(@template, page: @last.id)
      assert_select "main h1", "Last"
      get creative_template_preview_path(@template, page: root.id)
      assert_select "main h1", "Guide"
      get creative_template_preview_path(@template, page: denied.id)
      assert_select "main h1", "Start"
    end

    test "private, disabled and oversized guides leave the sample in place" do
      block("Private guide", context_ids: [ @template.id ])
      get creative_template_preview_path(@template)
      assert_select "main h1", copy("sample.pages").first
      root = guide(disabled_context_ids: [ @template.id ])
      get creative_template_preview_path(@template)
      assert_select "main h1", copy("sample.pages").first
      root.update!(data: { context_ids: [ @template.id ] })
      raises = ->(*, **) { raise PublicDocs::Page::TooLarge }
      PublicDocs::Page.stub(:new, raises) { get creative_template_preview_path(@template) }
      assert_select "main h1", copy("sample.pages").first
    end

    test "unpublished custom source renders for its reader and reports mistakes" do
      custom("<main onclick='bad()'>{{ current.label | escape }}<script></script></main>")
      get creative_template_preview_path(@template)
      assert_select "main", copy("sample.pages").first
      assert_select "main script, main[onclick]", count: 0
      custom("{{ nope }}")
      get creative_template_preview_path(@template)
      assert_select ".preview-message", /nope/
      assert_select "main", count: 0
      custom("{% comment %}x{% endcomment %}")
      get creative_template_preview_path(@template)
      assert_select ".preview-message", copy(:empty)
    end

    test "Default and plain text explain themselves" do
      @template.update!(description: "Default")
      get creative_template_preview_path(@template)
      assert_select ".preview-message", copy(:default)
      @template.update!(description: "Just words")
      get creative_template_preview_path(@template)
      assert_select ".preview-message", copy(:missing)
    end

    test "only readers of a template get its preview" do
      get creative_template_preview_path(block("Plain"))
      assert_response :not_found
      sign_out
      get creative_template_preview_path(@template)
      assert_response :forbidden
      SystemSetting.create!(key: "creatives_login_required", value: "true")
      get creative_template_preview_path(@template)
      assert_response :redirect
    end

    test "the title row carries the type and preview labels" do
      get creatives_path(id: @template.id)
      assert_select "creative-tree-row[is-title][data-creative-type=template]"
      assert_select "[data-template-preview-labels]" do |nodes|
        assert_equal copy(:open), JSON.parse(nodes.first["data-template-preview-labels"])["open"]
      end
    end

    test "the workspace tells the viewer where the engine is mounted" do
      get "/creatives", env: { "SCRIPT_NAME" => "/collavre" }
      labels = JSON.parse(css_select("[data-template-preview-labels]").first["data-template-preview-labels"])
      assert_equal "/collavre/creatives", labels["base"]
    end
  end
end
