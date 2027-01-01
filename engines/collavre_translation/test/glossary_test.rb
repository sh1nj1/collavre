require_relative "test_helper"

module CollavreTranslation
  class GlossaryTest < ActiveSupport::TestCase
    include TranslationQueueTestHelper

    setup do
      @term = TermLabel.find_by(locale: "ko", word: "콜라브")&.term ||
        Term.create!(labels: [ TermLabel.new(locale: "ko", word: "콜라브"), TermLabel.new(locale: "en", word: "Collavre") ])
    end

    test "uses any registered source and only the requested target" do
      @term.labels.create!(locale: "ja", word: "コラブ")
      assert_equal "Collavre", Translator.call("コラブ", "en")
      assert_equal "콜라브", Translator.call("コラブ", "ko")
      assert_equal "コラブ", Translator.call("Collavre", "ja")
      assert_equal "ja", ProtectedContent.new("コラブ", locale: "en").term_locale
      assert_equal "コラブ", ProtectedContent.new("コラブ", locale: "fr").masked
      assert_equal "コラブ", ProtectedContent.new("コラブ", locale: "ja").masked
    end

    test "French pain does not override English pain or affect its cache key" do
      Term.new.replace_labels!([ { locale: "fr", word: "pain" }, { locale: "ko", word: "빵" } ])
      english = "There is no pain without a reason in this English sentence."
      french = "Je voudrais acheter du pain pour le petit déjeuner."
      [ english, "no pain no gain" ].each do |text|
        assert_equal text, ProtectedContent.new(text, locale: "ko").masked
        assert_equal Digest::SHA256.hexdigest(text), Translation.digest(text)
      end
      protected = ProtectedContent.new(french, locale: "ko")
      assert_equal french.sub("pain", "빵"), protected.restore(protected.masked)
      assert_not_equal Digest::SHA256.hexdigest(french), Translation.digest(french)

      Term.new.replace_labels!([ { locale: "en", word: "pain" }, { locale: "ko", word: "통증" } ])
      protected = ProtectedContent.new(english, locale: "ko")
      assert_equal english.sub("pain", "통증"), protected.restore(protected.masked)
      assert_equal "pain", ProtectedContent.new("pain", locale: "ko").masked
    end

    test "Japanese and Chinese terms match inside unspaced sentences" do
      @term.labels.create!(locale: "ja", word: "コラブ")
      @term.labels.create!(locale: "zh", word: "协作")
      { "コラブは便利" => "Collavreは便利", "我用协作办公" => "我用Collavre办公" }.each do |text, expected|
        protected = ProtectedContent.new(text, locale: "en")
        assert_equal expected, protected.restore(protected.masked)
        assert_not_equal Digest::SHA256.hexdigest(text), Translation.digest(text)
      end
    end

    test "regional source labels match the detected base language and its cache key" do
      Term.new.replace_labels!([ { locale: "zh-Hant", word: "協作平台" }, { locale: "en", word: "Collab Hub" } ])
      Term.new.replace_labels!([ { locale: "fr-CA", word: "courriel" }, { locale: "ko", word: "전자우편" } ])
      Term.new.replace_labels!([ { locale: "ko-KR", word: "협업판" }, { locale: "en", word: "Board" } ])
      {
        [ "我們每天都使用協作平台來管理所有的專案文件以及團隊的工作進度", "zh", "en" ] => [ "協作平台", "Collab Hub" ],
        [ "Je voudrais envoyer un courriel à mes collègues avant la réunion.", "fr", "ko" ] => [ "courriel", "전자우편" ],
        [ "협업판에서는 모든 작업을 봅니다", "ko", "en" ] => [ "협업판", "Board" ]
      }.each do |(text, detected, target), (word, translation)|
        assert_equal detected, LanguageDetector.detect(text)
        protected = ProtectedContent.new(text, locale: target)
        assert_equal text.sub(word, translation), protected.restore(protected.masked)
        before = Translation.digest(text)
        TermLabel.find_by!(word: translation).update!(word: "Changed #{detected}")
        assert_not_equal before, Translation.digest(text)
      end
    end

    test "Latin labels registered as Korean accept particles without reliable detection" do
      Term.new.replace_labels!([ { locale: "ko", word: "PDD" }, { locale: "en", word: "Design Doc" } ])
      assert_nil LanguageDetector.detect("PDD는")
      { "PDD는" => "Design Doc는", "PDD" => "Design Doc", "PDD는 OK" => "PDD는 OK" }.each do |text, expected|
        protected = ProtectedContent.new(text, locale: "en", source: nil)
        assert_equal expected, protected.restore(protected.masked)
      end
    end

    test "particles after a spelling shared with Korean do not depend on label order" do
      [ %w[ja ko], %w[ko ja] ].each_with_index do |locales, index|
        labels = locales.map { |locale| { locale: locale, word: "PD#{index}" } }
        Term.new.replace_labels!([ *labels, { locale: "en", word: "Design Doc #{index}" } ])
        protected = ProtectedContent.new("PD#{index}는", locale: "en", source: nil)
        assert_equal "Design Doc #{index}는", protected.restore(protected.masked)
      end
    end

    test "conflicting regional labels are left to the provider" do
      Term.new.replace_labels!([ { locale: "en-US", word: "football" }, { locale: "ko", word: "미식축구" } ])
      Term.new.replace_labels!([ { locale: "en-GB", word: "football" }, { locale: "ko", word: "축구" } ])
      text = "We are going to watch the football match together this evening."
      assert_equal "en", LanguageDetector.detect(text)
      assert_equal text, ProtectedContent.new(text, locale: "ko").masked
    end

    test "regional variants of the target language are not rewritten" do
      Term.new.replace_labels!([ { locale: "en-GB", word: "colour" }, { locale: "en", word: "color" } ])
      assert_equal "colour", ProtectedContent.new("colour", locale: "en").masked
    end

    test "shared spellings within one concept still translate" do
      @term.labels.create!(locale: "fr", word: "Collavre")
      assert_equal "콜라브", Translator.call("Collavre", "ko")
    end

    test "ambiguous sources do not silently choose a translation" do
      Term.new.replace_labels!([ { locale: "fr", word: "Collavre" }, { locale: "ko", word: "다른" } ])
      assert_equal "Collavre", ProtectedContent.new("Collavre", locale: "ko").masked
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
      Term.new.replace_labels!([ { locale: "ko", word: "콜라브 앱" }, { locale: "en", word: "Collavre App" } ])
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

    test "restoring a term retries work discarded while queued" do
      use_translation_test_queue
      comment = creatives(:tshirt).comments.create!(user: users(:one), content: "Collavre")
      queued = Translation.request!(comment, "ko")
      @term.labels.find_by!(locale: "ko").update!(word: "변경")
      TranslateJob.perform_now(queued.id)

      @term.labels.find_by!(locale: "ko").update!(word: "콜라브")
      retry_record = Translation.request!(comment, "ko")
      assert_equal queued.source_digest, retry_record.source_digest
      assert_equal "processing", retry_record.status
      TranslateJob.perform_now(retry_record.id)
      assert_equal "콜라브", retry_record.reload.content
    ensure
      restore_translation_queue
    end

    test "protected comment terms leave the digest unchanged" do
      sources = [ "`Collavre`", "~~~
Collavre
~~~", "@Collavre", "https://example.org/Collavre",
        "[Collavre](https://example.org)", "@Collavre & `Collavre`" ]
      sources.each do |source|
        assert_equal Digest::SHA256.hexdigest(source), Translation.digest(source), source
      end
      mixed = "`Collavre`Collavre"
      assert_not_equal Digest::SHA256.hexdigest(mixed), Translation.digest(mixed)
    end

    test "creative keys use only decoded prose outside protected subtrees" do
      use_translation_test_queue
      creative = creatives(:tshirt)
      creative.update!(description: '<code>Collavre</code><span class="mention">Collavre</span><p>Other</p>')
      record = Translation.request!(creative, "ko")
      assert_equal Digest::SHA256.hexdigest(Translation.source(creative)), record.source_digest
      creative.update!(description: "<p>Collavr&#101;</p>")
      assert_not_equal Digest::SHA256.hexdigest(Translation.source(creative)), Translation.request!(creative, "ko").source_digest
    ensure
      restore_translation_queue
    end

    test "only affected source keys change on edit and deletion" do
      original = Translation.digest("콜라브는")
      english = Translation.digest("<p>Collavre</p>")
      unrelated = Translation.digest("A collab")
      @term.labels.find_by!(locale: "en").update!(word: "Brand")
      assert_not_equal original, Translation.digest("콜라브는")
      assert_not_equal english, Translation.digest("<p>Collavre</p>")
      edited = Translation.digest("콜라브는")
      @term.destroy!
      assert_not_equal edited, Translation.digest("콜라브는")
      assert_equal unrelated, Translation.digest("A collab")
    end
  end
end
