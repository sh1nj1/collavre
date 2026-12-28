require_relative "test_helper"

module CollavreTranslation
  class GlossaryTest < ActiveSupport::TestCase
    include TranslationQueueTestHelper

    setup do
      @term = Term.find_or_create_by!(ko: "콜라브", en: "Collavre")
    end

    test "protects nouns but leaves particles and copulas to the model" do
      client = Object.new
      client.define_singleton_method(:chat) do |messages|
        raise messages.inspect unless messages.first[:text] == "COLLAVRE_TOKEN_0_END란? COLLAVRE_TOKEN_1_END에서는"
        "What is COLLAVRE_TOKEN_0_END? In COLLAVRE_TOKEN_1_END"
      end
      Collavre::AiClient.stub :new, client do
        assert_equal "What is Collavre? In Collavre", Translator.call("콜라브란? 콜라브에서는", "en")
      end
    end

    test "longest match wins and code, links, mentions and unrelated words survive" do
      Term.create!(ko: "콜라브 앱", en: "Collavre App")
      source = "In collavre APP, Collavre, collab Collabrew MyCollavre Collavres @Collavre `Collavre` https://Collavre.io"
      protected = ProtectedContent.new(source, locale: "ko")
      assert_equal source.sub("collavre APP", "콜라브 앱").sub("Collavre", "콜라브"), protected.restore(protected.masked)
      assert_equal "콜라브레", ProtectedContent.new("콜라브레", locale: "en").masked
      assert_raises(ArgumentError) { protected.restore("oops") }
    end

    test "creative segments restore terms locally and skip code" do
      result = HtmlTranslator.call("<b>콜라브</b><code>콜라브</code>", "en")
      assert_equal [ { "original" => "콜라브", "translated" => "Collavre" } ], JSON.parse(result)
    end

    test "short comment translates locally even without reliable detection" do
      use_translation_test_queue
      comment = creatives(:tshirt).comments.create!(user: users(:one), content: "Collavre")
      record = Translation.request!(comment, "ko")
      TranslateJob.perform_now(record.id)
      assert_equal "콜라브", record.reload.content
      assert_equal "en", record.source_lang
    ensure
      restore_translation_queue
    end

    test "only affected source keys change on edit and deletion" do
      original = Translation.digest("콜라브는")
      english = Translation.digest("<p>Collavre</p>")
      unrelated = Translation.digest("A collab")
      @term.update!(en: "Brand")
      assert_not_equal original, Translation.digest("콜라브는")
      assert_not_equal english, Translation.digest("<p>Collavre</p>")
      edited = Translation.digest("콜라브는")
      @term.destroy!
      assert_not_equal edited, Translation.digest("콜라브는")
      assert_equal unrelated, Translation.digest("A collab")
    end
  end
end
