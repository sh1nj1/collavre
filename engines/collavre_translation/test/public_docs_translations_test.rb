require_relative "test_helper"

module CollavreTranslation
  class PublicDocsTranslationsTest < ActionDispatch::IntegrationTest
    include TranslationQueueTestHelper

    setup do
      use_translation_test_queue
      Collavre::SystemSetting.where(key: "creatives_login_required").destroy_all
      CollavreTranslation.model = "test-model"
      @owner = users(:one)
      @owner.update!(auto_translation_enabled: true)
      template = creative("Docs", data: { kind: "template" })
      @root = creative("가이드 문서", data: { context_ids: [ template.id ] })
      @page = creative("시작하기 안내", parent: @root)
      @body = creative("<p>버튼을 <strong>누르세요</strong> <code>버튼을 </code></p>", parent: @page)
      Collavre::CreativeShare.create!(creative: @root, user: nil, permission: :read)
      @provider = PublicDocsTranslations.new
    end

    teardown do
      restore_translation_queue
      CollavreTranslation.model = nil
    end

    def creative(description, **attributes)
      Collavre::Creative.create!(user: @owner, description: description, **attributes)
    end

    def translated(row, pairs, status: "completed", **attributes)
      Translation.create!(translatable: row, target_locale: "en", source_digest: Translation.digest(Translation.source(row)),
        status: status, content: pairs.map { |original, text| { original: original, translated: text } }.to_json, **attributes)
    end

    def visit_page(locale)
      get Collavre::Engine.routes.url_helpers.public_creative_path(public_id: @page.ensure_public_id!, slug: @page.public_slug, locale: locale)
      assert_response :success
    end

    test "a page shows cached translations, keeps code and requests what is missing once" do
      translated(@body, { "버튼을 " => "Press the ", "누르세요" => "button" })
      visit_page("en")
      assert_select "section#c-#{@body.id} p", /Press the button/
      assert_select "section#c-#{@body.id} code", "버튼을"
      assert_select "main h1", "시작하기 안내"
      assert_select ".translating"
      assert_equal [ @root.id, @page.id ].sort, Translation.where(status: "processing").pluck(:translatable_id).sort
      assert_no_difference(-> { Translation.count }) { visit_page("en") }
    end

    test "readers of the original language wait for nothing" do
      assert_no_difference(-> { Translation.count }) { visit_page("ko") }
      assert_select ".translating", count: 0
    end

    test "the owner's settings decide, the nearest one first" do
      translated(@page, { @page.description => "Getting started" })
      @owner.update!(auto_translation_enabled: false)
      assert_no_difference(-> { Translation.count }) { visit_page("en") }
      assert_select "main h1", "시작하기 안내"
      ChatPreference.create!(user: @owner, creative: @root, enabled: true)
      ChatPreference.create!(user: @owner, creative: @body, enabled: false)
      rows = [ @root, @page, @body ]
      assert_equal [ @root, @page ], ContentTranslationPolicy.publicly_enabled(rows)
      assert_equal rows.map { |row| ContentTranslationPolicy.enabled?(row, nil) }, [ true, true, false ]
    end

    test "failures retry after the cooldown and outdated translations do not show" do
      record = translated(@page, {}, status: "failed")
      @provider.translate([ @page ], "en", request: true)
      assert_equal "failed", record.reload.status
      record.update_columns(updated_at: 2.minutes.ago)
      assert_equal [ {}, 1 ], @provider.translate([ @page ], "en", request: true)
      record.update!(status: "completed", content: [ { original: "시작하기 안내", translated: "Start" } ].to_json)
      assert_match "Start", @provider.translate([ @page ], "en", request: false).first[@page.id]
      @page.update!(description: "바뀐 제목")
      assert_equal [ {}, 0 ], @provider.translate([ @page ], "en", request: false)
    end

    test "search reads translated text only" do
      translated(@page, { @page.description => "Getting 100% started" })
      translated(@body, { "버튼을 " => "Press the ", "누르세요" => "button" })
      scope = Collavre::Creative.where(id: [ @page.id, @body.id ])
      assert_equal [ @body.id ], @provider.search(scope, "BUTTON press", "en")
      assert_equal [ @page.id ], @provider.search(scope, "100%", "en")
      assert_empty @provider.search(scope, "original", "en")
      assert_empty @provider.search(scope, "버튼을", "en")
      assert_empty @provider.search(scope, "button", "ko")
      assert_empty @provider.search(scope, " ", "en")
      @body.update!(description: "<p>새 본문</p>")
      assert_empty @provider.search(scope, "button", "en")
    end

    test "outdated translations do not crowd out current search matches" do
      old = { translatable: @page, target_locale: "en", status: "completed",
        content: [ { original: "옛", translated: "walrus" } ].to_json }
      PublicDocsTranslations::SEARCH_BATCH.times { |index| Translation.create!(**old, source_digest: "old-#{index}") }
      translated(@body, { "버튼을 " => "The walrus " })
      scope = Collavre::Creative.where(id: [ @page.id, @body.id ])
      assert_equal [ @body.id ], @provider.search(scope, "walrus", "en")
    end

    test "a particle after a tag becomes a separate word, other joins stay" do
      pairs = [ [ "회원가입", "Sign up" ], [ "을 누르세요", "and continue" ], [ "끝", "!" ] ]
        .map { |original, text| { "original" => original, "translated" => text } }
      assert_equal "<p><b>Sign up</b> and continue<i>!</i></p>",
        HtmlTranslator.apply("<p><b>회원가입</b>을 누르세요<i>끝</i></p>", pairs)
    end

    test "nothing is translated when the engine is off or the language is unsupported" do
      assert_equal [ {}, 0 ], @provider.translate([ @page ], "fr", request: true)
      CollavreTranslation.stub(:enabled?, false) { assert_equal [ {}, 0 ], @provider.translate([ @page ], "en", request: true) }
    end
  end
end
