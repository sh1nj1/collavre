module CollavreGithub
  class RepositoryLink
    # GitHub Apps (review bots such as Codex) cannot join a link the way a
    # person does, so a link admin names the ones whose PR comments may reach
    # the AI. GitHub reserves the "[bot]" login suffix for Apps, and the author
    # type is checked as well, so a person cannot take a trusted login.
    module TrustedBots
      extend ActiveSupport::Concern

      BOT_LOGIN = /\A[a-z\d][a-z\d-]{0,98}\[bot\]\z/
      MAX_TRUSTED_BOTS = 20

      class_methods do
        def normalize_bot_login(value)
          login = value.to_s.strip.delete_prefix("@").downcase
          login = "#{login}[bot]" unless login.end_with?("[bot]")
          login if login.match?(BOT_LOGIN)
        end

        def trusted_bot?(links, github_user)
          return false unless github_user.is_a?(Hash) && github_user["type"] == "Bot"

          login = github_user["login"].to_s.downcase
          links.any? { |link| link.trusted_bot_logins.include?(login) }
        end
      end

      # false when the login is not a bot login or the list is full.
      def trust_bot!(value)
        login = self.class.normalize_bot_login(value)
        return false unless login

        with_lock do
          next true if trusted_bot_logins.include?(login)
          next false if trusted_bot_logins.size >= MAX_TRUSTED_BOTS

          update!(trusted_bot_logins: (trusted_bot_logins + [ login ]).sort)
        end
      end

      def untrust_bot!(value)
        with_lock { update!(trusted_bot_logins: trusted_bot_logins - [ value.to_s.downcase ]) }
      end
    end
  end
end
