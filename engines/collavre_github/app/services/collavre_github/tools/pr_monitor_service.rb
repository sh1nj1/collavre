# frozen_string_literal: true

require "sorbet-runtime"

module CollavreGithub
  module Tools
    # GitHub half of the core pr_monitor tool, reached through
    # CollavreGithub::ChangeRequestProvider.
    class PrMonitorService
      extend T::Sig
      include Concerns::PrRemoteState

      POLLING_NOTICE = "Webhooks are not registered for a localhost URL, so new PR comments " \
        "and reviews arrive through polling every 5 minutes."

      sig { params(topic_id: Integer, pr_url: String).returns(T::Hash[Symbol, T.untyped]) }
      def call(topic_id:, pr_url:)
        repo, pr_number = parse_pr_url(pr_url)

        topic = Collavre::Topic.find(topic_id)
        Collavre::Tools::TopicAuthorizer.authorize_feedback!(topic)
        state = remote_pr_state(topic, repo, pr_number) || "open"
        channel = if state == "open"
          claim_monitor(PrMonitorScope.new(topic, repo, pr_number).attach { attach_open_channel(topic, repo, pr_number) })
        else
          register_closed_channel(topic, repo, pr_number, state)
        end

        return { ok: true, status: "already_monitored", repo: repo, pr_number: pr_number, pr_state: state } unless channel

        result = {
          ok: true,
          channel_ref: "ch_#{channel.id}",
          topic: { id: topic.id, name: topic.name },
          creative: { id: topic.creative.id, title: topic.creative.creative_snippet },
          repo: repo,
          pr_number: pr_number,
          pr_state: channel.pr_state
        }
        return result unless channel.active?

        warning = ensure_webhook_events(topic, repo)
        result[:webhook_warning] = warning if warning
        result[:delivery_notice] = POLLING_NOTICE if CollavreGithub::WebhookEndpoint.loopback?(github_webhook_url)
        result
      end

      private

      def attach_open_channel(topic, repo, pr_number)
        channel, status = find_or_attach_channel(topic, repo, pr_number)
        channel.inject_into_topic!(channel.attached_message, always_route: false) if status != :noop
        channel
      end

      def monitor_user_id
        turn = Collavre::Current.agent_turn
        user = turn ? turn[:user] : Collavre::Current.user
        user.id if user && !user.ai_user? && !Collavre::Channel.bot?(user)
      end

      # Runs after PrMonitorScope releases the creative. Polling and webhooks hold
      # the channel lock while their comments update the creative's counter, so
      # waiting for a live channel with the creative locked would deadlock.
      def claim_monitor(channel)
        principal = monitor_user_id
        return channel if channel.nil? || principal.nil? || channel.config["monitor_user_id"]

        channel.with_lock do
          channel.update!(config: channel.config.merge("monitor_user_id" => principal)) unless channel.config["monitor_user_id"]
        end
        channel
      end

      def register_closed_channel(topic, repo, pr_number, state)
        channel = lookup_channel(topic, repo, pr_number)
        channel ||= create_closed_channel(topic, repo, pr_number, state)
        CollavreGithub::PrChannelStateUpdater.call(channel: channel, state: state).channel
      end

      def create_closed_channel(topic, repo, pr_number, state)
        CollavreGithub::GithubPrChannel.transaction(requires_new: true) do
          CollavreGithub::GithubPrChannel.create!(
            topic_id: topic.id,
            config: { "repo_full_name" => repo, "pr_number" => pr_number, "pr_state" => state },
            state: :detached
          )
        end
      rescue ActiveRecord::RecordNotUnique
        lookup_channel(topic, repo, pr_number) || raise
      end

      # Wraps Collavre::ChannelAttacher with PR-specific create attrs and a
      # PR-specific reactivation reset (pr_state back to "open"). The shared
      # attacher handles the create/reactivate/noop lifecycle, including the
      # concurrent insert race and dismissed_at clearing — Mirror
      # WebhooksController#maybe_auto_attach_channel reactivation, so the
      # chip resurfaces under the not_dismissed render scope.
      sig { params(topic: Collavre::Topic, repo: String, pr_number: Integer).returns([ CollavreGithub::GithubPrChannel, Symbol ]) }
      def find_or_attach_channel(topic, repo, pr_number)
        principal = monitor_user_id
        Collavre::ChannelAttacher.call(
          channel_class: CollavreGithub::GithubPrChannel,
          lookup: -> { lookup_channel(topic, repo, pr_number) },
          create_attrs: {
            topic_id: topic.id,
            config: { "repo_full_name" => repo, "pr_number" => pr_number, "pr_state" => "open", "monitor_user_id" => principal }
          },
          on_reactivate: ->(channel) {
            channel.config["monitor_user_id"] = principal
            channel.pr_state = "open" if channel.pr_state != "open"
          }
        )
      end

      # Make sure the repo's webhook subscribes to the PR-channel events
      # (issue_comment / pull_request_review / pull_request_review_comment).
      # Without these, GitHub never delivers comment payloads and the channel
      # silently misses them — exactly the bug that motivated this method.
      # Returns a warning string when provisioning cannot run or fails; nil on
      # success so the MCP response stays clean.
      def ensure_webhook_events(topic, repo)
        scoped_repository_ids(topic, repo).each do |repository_id|
          outcome = CollavreGithub::RepositoryProvisioningLock.with_lock(repository_id) do
            scoped_links = verified_scoped_repository_links_for(
              topic,
              repo,
              repository_id: repository_id
            )
            next :unverified if scoped_links.empty?

            all_failed = scoped_links.all? do |scoped_link|
              results = CollavreGithub::WebhookProvisioner.ensure_for_links(
                account: scoped_link.github_account,
                links: [ scoped_link ],
                webhook_url: github_webhook_url,
                force_hook_refresh: true
              )
              results.first&.last == :failed
            end
            if all_failed
              "webhook provisioning failed: GitHub API rejected the hook request (see logs)"
            end
          end
          next if outcome == :unverified

          # A nil outcome means a verified hook was refreshed successfully.
          # :shared is also success: the registered hook was patched before
          # WebhookProvisioner returned that status.
          return outcome
        end

        "no verified RepositoryLink found for #{repo} in topic creative scope; " \
          "webhook events not auto-provisioned"
      rescue => e
        Rails.logger.warn("[pr_monitor] webhook provisioning failed for #{repo}: #{e.class}: #{e.message}")
        "webhook provisioning failed: #{e.message}"
      end

      def scoped_repository_ids(topic, repo)
        candidate_ids = scoped_creative_ids(topic)
        return [] if candidate_ids.empty?

        CollavreGithub::RepositoryLink
          .where("LOWER(repository_full_name) = ?", repo.downcase)
          .where(creative_id: candidate_ids)
          .where.not(repository_id: nil)
          .distinct
          .pluck(:repository_id)
      end

      # Authorization and identity gate: a RepositoryLink for `repo` must live
      # in this topic's creative subtree, carry a stable repository id, and
      # resolve to that same id through its GitHub account. A stored name alone
      # is not safe provisioning evidence because GitHub can reuse a renamed
      # repository's old name.
      def verified_scoped_repository_links_for(topic, repo, repository_id:)
        candidate_ids = scoped_creative_ids(topic)
        return [] if candidate_ids.empty?

        candidates = CollavreGithub::RepositoryLink
          .where("LOWER(repository_full_name) = ?", repo.downcase)
          .where(creative_id: candidate_ids)
          .where(repository_id: repository_id)
          .order(:id)
          .to_a
        identities = {}

        candidates.uniq(&:github_account_id).select do |link|
          account = link.github_account
          next false if link.repository_id.blank? || account.nil?

          identity = identities.fetch(account.id) do
            identities[account.id] = CollavreGithub::Client.new(account).repository_identity(repo)
          rescue Octokit::Error, Faraday::Error => e
            Rails.logger.warn(
              "[pr_monitor] repository identity lookup failed for #{repo} through " \
              "account #{account.id}: #{e.class}: #{e.message}"
            )
            identities[account.id] = nil
          end
          identity&.id.to_s == link.repository_id.to_s
        end
      end

      def github_webhook_url
        CollavreGithub::WebhookEndpoint.url
      end
    end
  end
end
