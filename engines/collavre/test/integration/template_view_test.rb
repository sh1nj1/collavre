require "test_helper"

module Collavre
  class TemplateViewTest < ActionDispatch::IntegrationTest
    setup do
      SystemSetting.where(key: "creatives_login_required").destroy_all
      @user = users(:one)
      @docs = block("Docs", kind: "template")
      @blog = block("<p>Blog</p><pre><code>&lt;main&gt;&lt;h1&gt;Blog: {{ current.label | escape }}&lt;/h1&gt;&lt;/main&gt;</code></pre>", kind: "template")
      @root = block("Private guide", context_ids: [ @docs.id, @blog.id ])
      @page = block("Start", @root)
      @section = block("Account", @page)
      @body = block("<p>Secret steps</p>", @section)
      @last = block("Last", @root)
      sign_in_as @user, password: "password"
    end

    def block(description, parent = nil, **data)
      Creative.create!(user: @user, parent: parent, description: description, data: data)
    end

    def share(row, user, permission = :read)
      perform_enqueued_jobs { CreativeShare.create!(creative: row, user: user, permission: permission) }
    end

    def view_path(row, template = @docs, **options)
      creative_template_view_path(row, template: template.id, **options)
    end

    def menu(row)
      get creatives_path(id: row.id)
      assert_response :success
      css_select("#creative-overflow-menu a[data-template-view]").map { |link| [ link.text.squish, link["href"] ] }
    end

    def label(name) = I18n.t("collavre.public_docs.preview.view_as", name: name)

    test "the menu lists every template of a creative and of its ancestors" do
      expected = [ @docs, @blog ].zip(%w[Docs Blog])
      [ @root, @body ].each do |row|
        assert_equal expected.map { |template, name| [ label(name), view_path(row, template) ] }, menu(row)
      end
      assert_select "a[data-template-view][target=_blank][rel=noopener]", count: 2
      assert_empty menu(@docs)
    end

    test "the menu follows the context order, nearest guide first" do
      @root.update!(data: { context_ids: [ @docs.id, @blog.id ], context_order: [ @blog.id, @docs.id ] })
      assert_equal [ label("Blog"), label("Docs") ], menu(@root).map(&:first)
      @page.update!(data: { context_ids: [ @docs.id ] })
      assert_equal [ label("Docs"), label("Blog") ], menu(@page).map(&:first)
    end

    test "the public address uses the first template in the context order" do
      share(@root, nil)
      share(@blog, nil)
      sign_out
      address = public_creative_path(public_id: @root.ensure_public_id!, slug: @root.public_slug)
      get address
      assert_select ".directory"
      @root.update!(data: { context_ids: [ @docs.id, @blog.id ], context_order: [ @blog.id, @docs.id ] })
      get address
      assert_select "main h1", "Blog: Private guide"
    end

    test "disabled, default, sourceless and unreadable templates are not offered" do
      default = block("Default", kind: "template")
      words = block("Just words", kind: "template")
      note = block("Note")
      unnamed = block("<pre><code>&lt;main&gt;x&lt;/main&gt;</code></pre>", kind: "template")
      @root.update!(data: { context_ids: [ @docs, @blog, default, words, note, unnamed ].map(&:id), disabled_context_ids: [ @docs.id ] })
      assert_equal [ label("Blog"), label(I18n.t("collavre.public_docs.preview.unnamed")) ], menu(@root).map(&:first)
      get view_path(@root)
      assert_response :not_found
      share(@root, users(:two))
      sign_out
      sign_in_as users(:two), password: "password"
      assert_empty menu(@root)
      get view_path(@root, @blog)
      assert_response :not_found
    end

    test "linked pages open inside the reader's guide" do
      source = block("Linked article")
      block("Article body", source)
      link = Creative.create!(user: @user, parent: @root, origin: source)
      get view_path(@root, page: link.id)
      assert_response :success
      assert_select "main h1", "Linked article"
      assert_select "main section", /Article body/
    end

    test "a private guide renders for its reader and links stay in the view" do
      get view_path(@root)
      assert_response :success
      assert_includes response.headers["Cache-Control"], "no-store"
      assert_select "meta[name=robots][content=noindex]"
      assert_select ".directory a[href=?]", view_path(@root, page: @last.id)
      get view_path(@root, page: @page.id)
      assert_select "main h1", "Start"
      assert_select "section#c-#{@body.id} p", "Secret steps"
      assert_select "body[data-credentials=same-origin]"
      get view_path(@root, @blog, page: @page.id)
      assert_select "main h1", "Blog: Start"
      assert_nil @page.reload.public_id
    end

    test "opening a creative inside a guide lands on its page and block" do
      get view_path(@page)
      assert_redirected_to view_path(@root, page: @page.id)
      get view_path(@body, locale: "en")
      assert_redirected_to view_path(@root, page: @page.id, locale: "en", anchor: "c-#{@body.id}")
    end

    test "rows the reader cannot see stay out of pages and search" do
      share(@root, users(:two))
      share(@last, users(:two), :no_access)
      sign_out
      sign_in_as users(:two), password: "password"
      get view_path(@root)
      assert_select ".directory a", count: 1
      get view_path(@root, page: @last.id)
      assert_response :not_found
      assert_empty search("Last")
      assert_equal [ @body.id ], search("Secret").pluck("section")
    end

    test "a reader of one branch gets that branch as the guide" do
      share(@section, users(:two))
      sign_out
      sign_in_as users(:two), password: "password"
      assert_equal [ [ label("Docs"), view_path(@section) ] ], menu(@section)
      get view_path(@section)
      assert_response :success
      assert_select ".mast a", "Account"
      assert_no_match "Private guide", response.body
      assert_equal [ @body.id ], search("Secret", @section).pluck("page")
    end

    test "a linked creative opens its original and an archived one stands alone" do
      other = block("Shelf")
      link = Creative.create!(user: @user, parent: other, origin: @root)
      assert_equal 2, menu(link).size
      get view_path(link)
      assert_redirected_to view_path(@root)
      @page.update!(archived_at: Time.current)
      get view_path(@page)
      assert_response :success
      assert_select ".mast a", "Start"
    end

    test "strangers get neither the view nor its search" do
      sign_out
      get view_path(@root)
      assert_response :forbidden
      get search_creative_template_view_path(@root, template: @docs.id, q: "Secret")
      assert_response :forbidden
      SystemSetting.create!(key: "creatives_login_required", value: "true")
      get view_path(@root)
      assert_response :redirect
    end

    test "template mistakes and oversized guides are explained" do
      @blog.update!(description: "<pre><code>{{ nope }}</code></pre>")
      get view_path(@root, @blog)
      assert_select ".preview-message", /nope/
      raises = ->(*, **) { raise PublicDocs::Page::TooLarge }
      PublicDocs::Renderer.stub(:render_page, raises) { get view_path(@root) }
      assert_select ".preview-message", I18n.t("collavre.public_docs.preview.too_large")
      @blog.update!(description: "<pre><code>{% comment %}x{% endcomment %}</code></pre>")
      get view_path(@root, @blog)
      assert_select ".preview-message", I18n.t("collavre.public_docs.preview.empty")
    end

    test "private text is never sent for translation" do
      asked = []
      provider = Object.new
      provider.define_singleton_method(:translate) { |rows, _, request:| asked << request; [ {}, 0 ] }
      PublicDocs::Translations.stub(:current, provider) { get view_path(@root, locale: "en") }
      assert_response :success
      assert_equal [ false ], asked.uniq
    end

    def search(query, root = @root)
      get search_creative_template_view_path(root, template: @docs.id, q: query)
      assert_response :success
      response.parsed_body["results"]
    end
  end
end
