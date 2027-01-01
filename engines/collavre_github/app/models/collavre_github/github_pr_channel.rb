module CollavreGithub
  class GithubPrChannel < Collavre::ChangeRequestChannel
    self.table_name = "channels"

    before_create :initialize_discussion_tracking
    after_destroy_commit :broadcast_chips_changed

    def pr_url
      "https://github.com/#{repo_full_name}/pull/#{pr_number}"
    end

    PENDING_WORKFLOW_EVENT = "pending_workflow_event"

    # Keep a single monitor when identity repair meets a channel that a user
    # already attached under the canonical repository name. The explicit
    # canonical channel survives; topic comments are not owned by channels, so
    # removing the obsolete routing row loses no timeline content.
    def synchronize_repository_name!(canonical_full_name)
      return self if repo_full_name == canonical_full_name

      survivor = self.class
        .where(topic_id: topic_id, pr_number: pr_number)
        .where("LOWER(repo_full_name) = ?", canonical_full_name.to_s.downcase)
        .where.not(id: id)
        .first

      if survivor
        if preferred_over?(survivor)
          self.class.transaction do
            survivor.destroy!
            update!(config: config.merge("repo_full_name" => canonical_full_name))
          end
          return self
        end

        survivor.update!(
          config: survivor.config.merge("repo_full_name" => canonical_full_name)
        )
        destroy!
        survivor
      else
        update!(config: config.merge("repo_full_name" => canonical_full_name))
        self
      end
    end

    # Without a webhook (localhost install) events arrive by polling, so the
    # user is told updates can lag by up to one poll interval.
    def attached_message_text
      text = pr_t("attached_message", label: label, url: pr_url)
      return text unless CollavreGithub::WebhookEndpoint.loopback?

      "#{text}\n\n#{pr_t('polling_notice')}"
    end

    # Shown when GitHub's delivery could not be authenticated. Renders this
    # channel's OWN stored repo name, never the rejected payload's — the
    # payload is unverified by definition at the point this is built.
    def auth_failure_message
      pr_message(pr_t("auth_failure_message", repo: repo_full_name, label: label, url: pr_url))
    end

    def blocker_message(key, **options)
      pr_message(pr_t(key, label: label, url: pr_url, **options))
    end

    def discussion_poll_since
      config["discussion_poll_since"]&.to_time || last_event_at || created_at
    end

    def start_discussion_tracking!(since = discussion_poll_since)
      return if config.key?("discussion_poll_since")

      update!(config: config.merge("discussion_poll_since" => since.iso8601(6)))
    end

    # Both callers hold the channel lock so the message and its GitHub ID commit together.
    # A closing event also records, in the same transaction as the detach, that
    # +delivery+ still owes this topic's creative its workflow event.
    def deliver_event!(event:, payload:, delivery: nil)
      definition = PrDiscussionEvent::EVENTS[event]
      external_id = payload.dig(definition.resource, "id") if definition
      key = "#{event}:#{external_id}" if external_id.present?
      delivered = config.fetch("discussion_event_ids", [])
      return if key && delivered.include?(key)

      injected = handle(event: event, payload: payload)
      return unless injected

      start_discussion_tracking! if definition
      comment = if definition
        resource = payload.fetch(definition.resource)
        unless drop_discussion?(event, resource)
          inject_discussion!(injected, resource, payload["sender"], always_route: event == "pull_request_review_comment")
        end
      else
        inject_into_topic!(injected)
      end
      update!(config: config.merge("discussion_event_ids" => delivered + [ key ])) if key
      return unless event == "pull_request" && payload["action"] == "closed"

      self.config = config.merge(PENDING_WORKFLOW_EVENT => { "comment_id" => comment.id, "delivery" => delivery })
      detach!
    end

    # The closing comment whose workflow event +delivery+ has not dispatched
    # yet. Only the delivery that closed the channel owns it, so a redelivery
    # retries the dispatch while any other delivery leaves it alone.
    def pending_workflow_comment(delivery)
      pending = config[PENDING_WORKFLOW_EVENT]
      return unless pending.is_a?(Hash) && pending["delivery"] == delivery

      Collavre::Comment.find_by(id: pending["comment_id"])
    end

    def workflow_event_dispatched!
      update!(config: config.except(PENDING_WORKFLOW_EVENT)) if config.key?(PENDING_WORKFLOW_EVENT)
    end

    def handle(event:, payload:)
      return handle_pull_request(payload) if event == "pull_request"

      definition = PrDiscussionEvent::EVENTS[event]
      return unless definition && payload["action"] == definition.action
      return if event == "issue_comment" && !payload.dig("issue", "pull_request")

      send(definition.handler, payload.fetch(definition.resource))
    end

    private

    def drop_discussion?(event, resource)
      trigger = {
        "creative" => { "id" => topic.creative_id },
        "topic" => { "id" => topic.id },
        "comment" => { "content" => resource["body"].to_s, "author_login" => resource.dig("user", "login"),
                       "event" => event }
      }
      Collavre::Workflow::PreRoutingHooks.new(trigger).drop?
    end

    # Membership establishes who may speak under a local identity. Inline review
    # comments require attention even when the finding reads like a notification.
    def inject_discussion!(injected, resource, sender, always_route:)
      uid = resource.dig("user", "id")
      if (sender && sender["id"] != uid) || (resource["updated_at"] && resource["updated_at"] != resource["created_at"])
        return inject_into_topic!(injected, skip_dispatch: true)
      end

      author = RepositoryMembership.discussion_author(topic.creative, repo_full_name, uid)
      inject_into_topic!(author ? injected.with(speaker: author) : injected, always_route: always_route)
    end

    def initialize_discussion_tracking
      # GitHub event timestamps have second precision.
      self.config = config.reverse_merge("discussion_poll_since" => (created_at || Time.current).iso8601)
    end

    def preferred_over?(other)
      (lifecycle_priority(self) <=> lifecycle_priority(other)) == 1
    end

    def lifecycle_priority(channel)
      [
        channel.active? ? 1 : 0,
        channel.dismissed? ? 0 : 1
      ]
    end

    def handle_pull_request(payload)
      return nil unless payload["action"] == "closed"
      pr = payload["pull_request"]
      new_state = pr["merged"] ? "merged" : "closed_without_merge"

      # pr_state is updated atomically with the closing comment: the dispatch
      # path wraps both `handle` and `inject_into_topic!` in a single with_lock
      # transaction, so an inject failure rolls this update back too. That is
      # the intended behavior — we don't want the chip to flash merged/closed
      # without the matching closing message in the timeline.
      self.pr_state = new_state
      save!

      closed_message(new_state)
      # Detach is performed by the webhook controller AFTER injecting this
      # message, so the chip stays visible until the closing comment lands.
    end

    def handle_review_submitted(review)
      body = review["body"].to_s
      return nil if body.strip.empty?

      author = review.dig("user", "login")
      return nil if ignored_actor?(author)
      state = review["state"]
      pr_message(pr_t("review_submitted_message", author: author, state: state, label: label, body: body))
    end

    def handle_review_comment(comment)
      author = comment.dig("user", "login")
      return nil if ignored_actor?(author)
      path = comment["path"]
      line = comment["line"]
      body = comment["body"].to_s

      location =
        if path && line
          pr_t("review_comment_location_path_line", path: path, line: line)
        elsif path
          pr_t("review_comment_location_path", path: path)
        else
          ""
        end
      pr_message(pr_t("review_comment_message", author: author, label: label, location: location, body: body))
    end

    def handle_issue_comment(comment)
      author = comment.dig("user", "login")
      return nil if ignored_actor?(author)
      body = comment["body"].to_s

      pr_message(pr_t("comment_message", author: author, label: label, body: body))
    end

    def ignored_actor?(login)
      Array(config["ignore_actor_logins"]).include?(login)
    end

    def i18n_scope
      "collavre_github.channel.pr"
    end
  end
end
