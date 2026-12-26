module Collavre
  class User
    # Tells the three kinds of account apart: AI agents carry an LLM vendor, the
    # Channel notification bot has a reserved email, and the rest are people.
    module AccountKind
      def ai_user?
        llm_vendor.present?
      end

      def bot?
        email == Channel::BOT_EMAIL
      end
    end
  end
end
