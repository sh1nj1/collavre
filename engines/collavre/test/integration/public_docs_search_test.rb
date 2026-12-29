require "test_helper"
require "active_support/testing/constant_stubbing"

module Collavre
  class PublicDocsSearchTest < ActionDispatch::IntegrationTest
    include ActiveSupport::Testing::ConstantStubbing

    # Stands in for the optional translation engine.
    class FakeTranslations
      def initialize(html, waiting: 0, &failure)
        @html, @waiting, @failure = html, waiting, failure
      end

      def translate(rows, locale, request:)
        @failure&.call
        return [ {}, 0 ] unless locale == "en"

        [ @html.slice(*rows.map(&:id)), request ? @waiting : 0 ]
      end

      def search(scope, query, locale)
        @failure&.call
        return [] unless locale == "en"

        scope.where(id: @html.select { |_, html| html.downcase.include?(query.downcase) }.keys).pluck(:id)
      end
    end

    setup do
      SystemSetting.where(key: "creatives_login_required").destroy_all
      @provider = PublicDocs::Translations.current
      PublicDocs::Translations.register(nil)
      @template = block("Docs", kind: "template")
      @root = block("Guide", context_ids: [ @template.id ])
      @page = block("Start", @root)
      @section = block("Account", @page)
      @body = block("<p>#{"filler " * 30}Press the <strong>zebra</strong> button</p>", @section)
      @last = block("Zebra page", @root)
      @outside = block("zebra elsewhere")
      publish(@root)
      publish(@outside)
    end

    teardown { PublicDocs::Translations.register(@provider) }

    def block(description, parent = nil, **data)
      Creative.create!(user: users(:one), parent: parent, description: description, data: data)
    end

    def publish(row)
      perform_enqueued_jobs { CreativeShare.create!(creative: row, user: nil, permission: :read) }
    end

    def path(row, **params)
      public_creative_path(public_id: row.ensure_public_id!, slug: row.public_slug.presence, **params)
    end

    def search(query, root: @root, **params)
      get public_creative_search_path(public_id: root.ensure_public_id!, q: query, **params)
      assert_response :success
      response.parsed_body["results"]
    end

    test "matches body text and names the page and block that show it" do
      results = search("ZEBRA")
      assert_equal [ [ @last.id, nil ], [ @page.id, @body.id ] ], results.map { |row| row.values_at("page", "section") }.sort_by { |row| row.last.to_i }
      body = results.find { |row| row["section"] == @body.id }
      assert_equal "Start", body["title"]
      assert_match(/\A\.\.\..*Press the zebra button\z/, body["text"])
      assert_equal "Zebra page", results.find { |row| row["page"] == @last.id }["text"]
      assert_empty search("  ")
      assert_empty search("nothing-like-this")
    end

    test "linked pages use the guide address and search points to the visible placement" do
      body = block("Quokka details", @outside)
      link = Creative.create!(user: users(:one), parent: @root, origin: @outside)
      url = path(@root, linked_page: link.id)
      get path(@root)
      assert_select ".directory a[href=?]", url, text: /zebra elsewhere/
      get url
      assert_response :success
      assert_select "main h1", "zebra elsewhere"
      assert_select "section#c-#{body.id}", /Quokka details/
      assert_equal [ [ link.id, body.id ] ], search("quokka").map { |hit| hit.values_at("page", "section") }
      assert_equal [ link.id ], search("elsewhere").pluck("page")
      @outside.update!(archived_at: Time.current)
      get url
      assert_response :not_found
      assert_empty search("quokka")
    end

    test "linked selection survives canonical and signed-in redirects" do
      link = Creative.create!(user: users(:one), parent: @root, origin: @outside)
      get path(@root, slug: "old", linked_page: link.id, lang: "ko")
      assert_redirected_to path(@root, linked_page: link.id, lang: "ko")
      follow_redirect!
      assert_select "main h1", "zebra elsewhere"

      sign_in_as users(:one), password: "password"
      get path(@root, linked_page: link.id, lang: "ko")
      assert_redirected_to creative_template_view_path(@root, template: @template.id, page: link.id, lang: "ko")
      follow_redirect!
      assert_select "main h1", "zebra elsewhere"
      get path(@root, linked_page: @section.id)
      assert_response :not_found
    end

    test "search budgets navigation and descendants separately for each article" do
      link = Creative.create!(user: users(:one), parent: @root, origin: @outside)
      child = block("Quokka", @outside)
      stub_const(PublicDocs::Page, :MAX_ROWS, 4) do
        assert_equal [ link.id ], search("quokka").pluck("page")
        block("Overflow", child)
        get path(@root, linked_page: link.id)
        assert_response :not_found
        assert_empty search("quokka")
        assert_equal [ @last.id ], search("zebra").pluck("page")
      end
      stub_const(PublicDocs::Page, :MAX_ROWS, 2) { assert_empty search("zebra") }
    end

    test "linked translations use the source and cycles stop at the guide" do
      link = Creative.create!(user: users(:one), parent: @root, origin: @outside)
      Creative.create!(user: users(:one), parent: @outside, origin: @root)
      PublicDocs::Translations.register(FakeTranslations.new({ @outside.id => "Gazelle" }))
      get path(@root, linked_page: link.id, locale: "en")
      assert_select "main h1", "Gazelle"
      assert_select "main section", count: 1
      assert_equal [ link.id ], search("gazelle", locale: "en").pluck("page")
    end

    test "a page linking above its guide shows the guide without repeating its pages" do
      parent = block("Library")
      publish(parent)
      @root.update!(parent: parent)
      link = Creative.create!(user: users(:one), parent: @last, origin: parent)
      get path(@last)
      assert_response :success
      assert_equal [ "c-#{link.id}", "c-#{@root.id}" ], css_select("main section[id]").pluck("id")
    end

    test "a link outside the guide cannot be opened through its address" do
      link = Creative.create!(user: users(:one), parent: @last, origin: @outside)
      get path(@root, linked_page: link.id)
      assert_response :not_found
    end

    test "private origins are absent from navigation, direct requests and search" do
      link = Creative.create!(user: users(:one), parent: @root, origin: block("Invisible"))
      get path(@root)
      assert_no_match "Invisible", response.body
      get path(@root, linked_page: link.id)
      assert_response :not_found
      assert_empty search("Invisible")
    end

    test "leaves out archived and denied branches but includes readable linked sections" do
      @section.update!(archived_at: Time.current)
      denied = block("zebra denied", @last)
      CreativeShare.create!(creative: denied, user: nil, permission: :no_access)
      link = Creative.create!(user: users(:one), parent: @last, origin_id: @outside.id)
      get path(@last)
      assert_select "section#c-#{link.id}", /zebra elsewhere/
      assert_equal [ nil, link.id ], search("zebra").pluck("section").sort_by(&:to_i)
    end

    test "matches in hidden branches do not use up the result limit" do
      hidden = block("Hidden", @page)
      Creatives::IndexQuery::SIMPLE_SEARCH_LIMIT.times { block("walrus", hidden) }
      hidden.update!(archived_at: Time.current)
      shown = block("<p>A much longer visible walrus</p>", @section)
      assert_equal [ shown.id ], search("walrus").pluck("section")
    end

    test "only public guides can be searched, whoever is signed in" do
      private_root = block("Private zebra")
      block("zebra child", private_root)
      sign_in_as users(:one), password: "password"
      get public_creative_search_path(public_id: private_root.ensure_public_id!, q: "zebra")
      assert_response :not_found
      block("zebra secret", @page).tap { |row| CreativeShare.create!(creative: row, user: nil, permission: :no_access) }
      assert_equal 2, search("zebra").size
    end

    test "a match without the literal word shows its own text" do
      IndexQueryStub.with([ @section ]) { assert_equal "Account", search("signup").sole["text"] }
    end

    module IndexQueryStub
      def self.with(rows)
        result = Struct.new(:creatives).new(rows)
        Creatives::IndexQuery.stub(:new, ->(**) { Struct.new(:call).new(result) }) { yield }
      end
    end

    test "pages expose their search address, languages and theme switch" do
      get path(@page, locale: "ko")
      assert_select "html[lang=ko]"
      assert_select "body[data-search=?]", public_creative_search_path(public_id: @root.public_id, locale: "ko")
      assert_select ".tools [data-action=searchCreatives]"
      assert_select ".tools [data-action=toggleTheme][aria-label]"
      assert_select ".tools a[hreflang]", count: 1
      assert_select ".tools a[hreflang=en][href=?]", path(@page, locale: "en"), "English"
      assert_select "a.home[href=?]", path(@root, locale: "ko")
      get path(@page, locale: "en")
      assert_select ".tools a[hreflang=ko][href=?]", path(@page, locale: "ko"), "한국어"
    end

    test "a moved slug keeps the chosen language" do
      get public_creative_path(public_id: @page.ensure_public_id!, slug: "old", locale: "ko")
      assert_redirected_to path(@page, locale: "ko")
    end

    test "translated text replaces labels, bodies and search results" do
      html = { @page.id => "<p>Getting started</p>", @body.id => "<p>Click the giraffe</p>" }
      PublicDocs::Translations.register(FakeTranslations.new(html, waiting: 1))
      get path(@page, locale: "en")
      assert_select "title", /\AGetting started/
      assert_select "main h1", "Getting started"
      assert_select ".entry a", "Getting started"
      assert_select "section#c-#{@body.id} p", "Click the giraffe"
      assert_select "section#c-#{@section.id} h2", "Account"
      assert_select ".translating[role=status]"
      assert_select "body:not([data-translating='0'])"
      result = search("giraffe", locale: "en").sole
      assert_equal [ @page.id, @body.id, "Getting started", "Click the giraffe" ], result.values_at("page", "section", "title", "text")
      get path(@page, locale: "ko")
      assert_select "main h1", "Start"
      assert_select ".translating", count: 0
    end

    test "content follows the browser language, and crawlers that state none get the original" do
      PublicDocs::Translations.register(FakeTranslations.new({ @page.id => "<p>Getting started</p>" }))
      get path(@page), headers: { "Accept-Language" => "en-US,en" }
      assert_select "main h1", "Getting started"
      get path(@page)
      assert_select "main h1", "Start"
    end

    test "a failing translation leaves the original page and search available" do
      PublicDocs::Translations.register(FakeTranslations.new({}) { raise IOError })
      get path(@page, locale: "en")
      assert_select "main h1", "Start"
      assert_equal 2, search("zebra", locale: "en").size
    end

    test "a template preview has no search and switches language over the viewer's setting" do
      users(:one).update!(locale: "en")
      sign_in_as users(:one), password: "password"
      get creative_template_preview_path(@template, locale: "ko")
      assert_select "html[lang=ko]"
      assert_select "body[data-preview]:not([data-search])"
      assert_select ".tools a[hreflang=en]"
      assert_select "a.home[href=?]", creative_template_preview_path(@template, page: 0, locale: "ko")
    end
  end
end
