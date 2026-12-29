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

    def copy(key, **options) = I18n.t("collavre.public_docs.preview.#{key}", **options)

    def custom(source)
      @template.update!(description: "<pre><code>#{ERB::Util.html_escape(source)}</code></pre>")
    end

    def sample(title = "Coffee guide", body: "Intro\n\n## Origin\n\n| Bean | Taste |\n|---|---|\n| Kenya | Bright |\n\n### Roast\n\n```sh\nroast --light\n```")
      { "title" => title, "pages" => [ { "title" => "Choosing beans", "body" => body }, { "title" => "Brewing", "body" => "Pour **slowly**." } ] }
    end

    def store(value) = @template.update!(data: @template.data.merge("template_sample" => value))

    def built_in_page = copy("sample.pages").first[:title]

    test "a template without its own sample renders built-in pages that link to each other" do
      get creative_template_preview_path(@template)
      assert_response :success
      assert_equal "no-store", response.headers["Cache-Control"][/no-store/]
      assert_select "body[data-preview]"
      assert_select "main h1", built_in_page
      assert_select "main pre code"
      assert_select "main table td"
      assert_select "main ul li"
      assert_select ".entry a[href=?]", creative_template_preview_path(@template, page: 2)
      get creative_template_preview_path(@template, page: 0)
      assert_select "main h1", copy("sample.title")
      assert_select ".directory a", count: copy("sample.pages").size
      get creative_template_preview_path(@template, page: "99")
      assert_select "main h1", built_in_page
    end

    test "the built-in sample follows the page language" do
      %w[en ko].each do |code|
        get creative_template_preview_path(@template, locale: code)
        assert_select "main h1", I18n.t("collavre.public_docs.preview.sample.pages", locale: code).first[:title]
      end
    end

    test "the template's own sample is laid out as pages, headings and blocks" do
      store(sample)
      get creative_template_preview_path(@template)
      assert_select ".mast > a", "Coffee guide"
      assert_select "main h1", "Choosing beans"
      assert_select "main section p", "Intro"
      assert_select "main section h2", "Origin"
      assert_select "main section h3", "Roast"
      assert_select "main td", "Kenya"
      assert_select "main pre code", /roast --light/
      assert_select ".toc a", count: 2
      assert_select ".toc a.level-2", "Origin"
      href = css_select(".toc a.level-2").first["href"]
      assert_select "section#{href} h2", "Origin"
      get creative_template_preview_path(@template, page: 2)
      assert_select "main strong", "slowly"
      assert_select "footer a[href=?]", creative_template_preview_path(@template, page: 1)
    end

    test "a sample stored per language follows the page language" do
      store("en" => sample("Coffee"), "ko" => sample("커피"))
      get creative_template_preview_path(@template, locale: "ko")
      assert_select ".mast > a", "커피"
      get creative_template_preview_path(@template, locale: "en")
      assert_select ".mast > a", "Coffee"
      store("ko" => sample("커피"))
      get creative_template_preview_path(@template, locale: "en")
      assert_select ".mast > a", "커피"
    end

    test "sample markup is sanitized and a malformed sample falls back" do
      store(sample(body: "<p onclick='bad()'>Hi</p><script>bad()</script>"))
      get creative_template_preview_path(@template)
      assert_select "main p", "Hi"
      assert_select "main [onclick], main script", count: 0
      [ "text", { "title" => "No pages" }, sample(body: "![x](data:image/png;base64,iVBORw0KGgo=)") ].each do |bad|
        store(bad)
        assert_no_difference -> { ActiveStorage::Blob.count } do
          get creative_template_preview_path(@template)
        end
        assert_select "main h1", built_in_page
      end
    end

    test "a public guide using the template never replaces the sample" do
      root = block("Guide", context_ids: [ @template.id ])
      page = block("Start", root)
      perform_enqueued_jobs { CreativeShare.create!(creative: root, user: nil, permission: :read) }
      get creative_template_preview_path(@template, page: page.id)
      assert_select "main h1", built_in_page
      assert_select ".mast > a", copy("sample.title")
    end

    test "unpublished custom source renders for its reader and reports mistakes" do
      custom("<main onclick='bad()'>{{ current.label | escape }}<script></script></main>")
      get creative_template_preview_path(@template)
      assert_select "main", built_in_page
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
