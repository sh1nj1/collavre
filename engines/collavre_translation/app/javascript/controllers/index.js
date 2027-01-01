import TranslationTermController from "./translation_term_controller"
import TermLanguagesController from "./term_languages_controller"
import ChatPreferenceController from "./chat_preference_controller"
import CreativeTranslationsController from "./creative_translations_controller"
import TranslationPreferenceController from "./translation_preference_controller"
import CommentTranslationController from "./comment_translation_controller"

import CommentTranslationReaderController from "./comment_translation_reader_controller"

export function registerControllers(application) {
  application.register("translation-term", TranslationTermController)
  application.register("term-languages", TermLanguagesController)
  application.register("chat-preference", ChatPreferenceController)
  application.register("creative-translations", CreativeTranslationsController)
  application.register("translation-preference", TranslationPreferenceController)
  application.register("comment-translation-reader", CommentTranslationReaderController)
  application.register("comment-translation", CommentTranslationController)
}
