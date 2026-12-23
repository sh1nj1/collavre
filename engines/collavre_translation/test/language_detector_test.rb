require_relative "test_helper"

module CollavreTranslation
  class LanguageDetectorTest < ActiveSupport::TestCase
    test "detects English and Korean with the actual local detector" do
      assert_equal "en", LanguageDetector.detect("This is a sufficiently long English sentence explaining how automatic comment translation works.")
      assert_equal "ko", LanguageDetector.detect("자동 번역 기능은 사용자의 언어 설정에 맞게 댓글을 번역하고 원문도 볼 수 있도록 제공합니다.")
    end

    test "short Hangul prose is Korean while mixed scripts stay uncertain" do
      [ "안녕", "감사합니다!", "ㅋㅋ", "한글 `code` https://example.com" ].each do |text|
        assert_equal "ko", LanguageDetector.detect(text)
      end
      [ "한글 English", "漢字", "`한글`", "@한글:" ].each do |text|
        assert_nil LanguageDetector.detect(text)
      end
    end

    test "Korean prose mixed with technical terms is Korean when CLD3 misreads it" do
      # CLD3 reports Hindi for the first message and nothing reliable for the second.
      [
        <<~TEXT,
          Collavre 스킬로 관련 크리에이티브와 소스 코드를 확인하겠습니다. 템플릿을 맞춰야 하는 코드가 있으면 해당 크리에이티브에 토픽을 열겠습니다.

          @Someone: 소스에 PDD 기본 템플릿이 있습니다. 현재 코드는 제목과 본문을 한 크리에이티브에 저장하고, 기본 안내에는 루트 `.ppt-slide`의 `data-ppt-format` 필수 규칙과 저장 후 슬라이드 뷰 확인이 빠져 있어 수정이 필요합니다.
        TEXT
        "collavre_translation engine 에 추가하는 거지? 설정 UI 는 어디서 제공?"
      ].each do |text|
        assert_equal "ko", LanguageDetector.detect(text)
      end
    end

    test "English prose quoting a few Korean words stays English" do
      assert_equal "en", LanguageDetector.detect(
        "The settings page shows the label 번역 next to the toggle, and it should follow the reader's saved language preference."
      )
    end

    test "short code URL and mention only messages stay untranslated" do
      [ "OK", "👍", "`some_long_function_name()`", "https://example.com/a_long_path @Someone:" ].each do |text|
        assert_nil LanguageDetector.detect(text)
      end
    end

    test "unreliable or low probability results stay untranslated" do
      detector = Object.new
      result = Struct.new(:language, :probability, :reliable?).new(:en, 0.7, true)
      detector.define_singleton_method(:find_language) { |_| result }
      CLD3::NNetLanguageIdentifier.stub :new, detector do
        assert_nil LanguageDetector.detect("A sufficiently long English sentence.")
        result.probability = 1.0
        result[2] = false
        assert_nil LanguageDetector.detect("A sufficiently long English sentence.")
      end
      detector.define_singleton_method(:find_language) { |_| nil }
      CLD3::NNetLanguageIdentifier.stub :new, detector do
        assert_nil LanguageDetector.detect("A sufficiently long English sentence.")
      end
    end
  end
end
