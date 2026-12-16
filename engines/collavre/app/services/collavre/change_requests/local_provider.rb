# frozen_string_literal: true

module Collavre
  module ChangeRequests
    # Pull requests recorded in Collavre for repositories without a hosting
    # service. Review happens in the topic; the diff and commits are the
    # snapshot the author uploaded (see Collavre::ChangeRequest).
    class LocalProvider < Provider
      PATH_RE = %r{(?:\A|/)change_requests/(\d+)/?\z}
      DIFF_MAX_LENGTH = 10_000

      def key
        :local
      end

      def ref_for(url)
        match = url.match(PATH_RE)
        return unless match

        Ref.new(repository: nil, number: match[1].to_i, url: url)
      end

      def handles_repository?(_topic, _repository)
        true
      end

      # Calling again for the same open head branch refreshes that pull request
      # instead of opening a second one.
      def create(topic:, repository:, base:, head:, title:, body: nil, diff: nil, commits: nil)
        creative = topic.creative
        record, status = creative.with_lock do
          existing = ChangeRequest.open.find_by(creative: creative, repository: repository, head_branch: head)
          attrs = { base_branch: base, title: title, body: body, diff: diff, commits: Array(commits) }
          next [ refresh(existing, attrs), "updated" ] if existing

          [ ChangeRequest.create!(creative: creative, repository: repository, head_branch: head,
                                  author: Collavre::Current.user, **attrs), "created" ]
        end
        channel = attach(topic, record)
        summary(record).merge(ok: true, status: status, channel_ref: "ch_#{channel.id}")
      end

      def details(topic:, ref:)
        record = find!(ref)
        summary(record).merge(
          title: record.title,
          body: record.body.to_s.truncate(2000),
          merged: record.state == "merged",
          author: record.author&.name,
          created_at: record.created_at.iso8601,
          updated_at: record.updated_at.iso8601,
          merged_at: record.merged_at&.iso8601,
          merge_commit_sha: record.merge_commit_sha,
          base_branch: record.base_branch,
          head_branch: record.head_branch
        )
      end

      def diff(topic:, ref:, max_length: nil)
        diff = find!(ref).diff
        return { error: I18n.t("collavre.change_requests.errors.no_diff"), diff: nil } if diff.blank?

        max_length ||= DIFF_MAX_LENGTH
        truncated = diff.length > max_length
        text = truncated ? "#{diff[0, max_length]}\n...\n[Diff truncated to #{max_length} characters]" : diff
        { diff: text, truncated: truncated, original_length: diff.length }
      end

      def commits(topic:, ref:)
        messages = find!(ref).commits
        { commits: messages.map.with_index(1) { |message, index| { index: index, message: message } },
          count: messages.size }
      end

      # The repository is on the author's machine, so the squash merge itself
      # happens there; this records that it did.
      def merge(topic:, ref:, merge_commit_sha: nil)
        record = find!(ref, :write)
        merged = record.with_lock do
          next false unless record.open?

          record.transition_to!("merged", merged_by: Collavre::Current.user, merge_commit_sha: merge_commit_sha)
          true
        end
        return { ok: false, error: not_open_error(record) } unless merged

        summary(record).merge(ok: true, merge_commit_sha: record.merge_commit_sha)
      end

      def monitor(topic:, ref:)
        record = find!(ref)
        channel = attach(topic, record)
        summary(record).merge(ok: true, channel_ref: "ch_#{channel.id}",
                              topic: { id: topic.id, name: topic.name })
      end

      # Without a state, the chips are brought back in line with the record.
      def set_state(topic:, ref:, state: nil)
        record = find!(ref, :write)
        previous = record.with_lock do
          was = record.state
          if state
            record.transition_to!(state, merged_by: (Collavre::Current.user if state == "merged"))
          else
            record.sync_channels!
          end
          was
        end
        summary(record).merge(ok: true, previous_state: previous, state_source: state ? "explicit" : "local")
      end

      private

      # A local pull request belongs to a creative. The tool authorized the
      # caller on the topic they are working in, which may be a different
      # creative, so the pull request's own creative is checked here: read to
      # see it, write to change its state.
      def find!(ref, level = :read)
        record = ChangeRequest.find(ref.number)
        Collavre::Tools::TopicAuthorizer.authorize_creative!(record.creative, level)
        record
      end

      # Refreshing replaces what reviewers are reading, so it is the author's
      # to do, or someone's who may write to the creative. Feedback permission
      # is enough to open a pull request, not to rewrite another person's.
      def refresh(record, attrs)
        unless record.author == Collavre::Current.user
          Collavre::Tools::TopicAuthorizer.authorize_creative!(record.creative, :write)
        end
        record.tap { |pr| pr.update!(attrs) }
      end

      def not_open_error(record)
        state = I18n.t("collavre.channel.pr.badge.#{record.state}")
        I18n.t("collavre.change_requests.errors.not_open", state: state)
      end

      # The row lock is the one transition_to! takes, and taking it reloads the
      # record: the chip is created from the state in the database and cannot
      # be added between a merge or closure and the chips following it. Every
      # attach of a local pull request goes through this lock, so two of them
      # cannot race each other into ChannelAttacher's unique-violation path.
      def attach(topic, record)
        record.with_lock { attach_locked(topic, record) }
      end

      def attach_locked(topic, record)
        lookup = -> { LocalPrChannel.find_by(topic_id: topic.id, repo_full_name: record.repository, pr_number: record.id) }
        channel, status = Collavre::ChannelAttacher.call(
          channel_class: LocalPrChannel,
          lookup: lookup,
          create_attrs: {
            topic_id: topic.id,
            state: record.open? ? :active : :detached,
            config: { "repo_full_name" => record.repository, "pr_number" => record.id, "pr_state" => record.state }
          },
          on_reactivate: ->(existing) { reconcile(existing, record) }
        )
        channel.inject_into_topic!(channel.attached_message, always_route: false) if status == :created && record.open?
        channel
      end

      # ChannelAttacher reactivates before calling this; a chip for a pull
      # request that is no longer open goes back to detached with its badge.
      def reconcile(channel, record)
        channel.pr_state = record.state
        channel.state = :detached unless record.open?
      end

      def summary(record)
        { provider: key.to_s, pr_url: record.path, number: record.number,
          repo: record.repository, pr_state: record.state }
      end
    end
  end
end
