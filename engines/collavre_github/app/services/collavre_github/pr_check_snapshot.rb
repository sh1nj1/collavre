# frozen_string_literal: true

module CollavreGithub
  class PrCheckSnapshot
    STATE = "pr_rule_matches"

    def initialize(channel, pr)
      @channel = channel
      @pr = pr
      @resources = {}
      @topic = channel.topic
      @creative_id = @topic.creative_id
      @hooks = Collavre::Workflow::EmissionHooks.new("github_pr_checked", @topic.creative, @topic, source: "github_poll")
    end

    def collect(event, resources)
      @resources[event] = resources
    end

    def complete(client, runs, statuses)
      return unless @hooks.any? && runs && statuses && @resources.values.none?(&:nil?)

      reactions = client.pull_request_discussion(@channel.repo_full_name, "issues/#{@channel.pr_number}/reactions")
      return unless reactions

      @snapshot = {
        "repository" => @channel.repo_full_name, "number" => @channel.pr_number, "html_url" => @channel.pr_url,
        **pr_details,
        "head" => @pr.head.sha, "mergeable" => @pr.mergeable, "conflict" => @pr.mergeable.nil? ? nil : !@pr.mergeable,
        "ci" => ci_state(runs, statuses), "reviews" => reviews,
        "likes" => reactions.filter_map { |r| r.dig("user", "login") if r["content"] == "+1" }.uniq,
        "last_comment" => last_comment
      }
    end

    def publish
      return unless @snapshot && @channel.topic_id == @topic.id && Collavre::Workflow::Invocation.usable_topic?(@topic.reload, @creative_id)

      previous = @channel.config.fetch(STATE, {})
      state = @hooks.call(previous, "pr" => @snapshot, "source_channel_id" => @channel.id)
      @channel.update!(config: @channel.config.merge(STATE => state)) unless previous == state
    end

    private

    # Built as statements so every field is a coverable line of its own.
    def pr_details
      details = { "title" => @pr.title, "description" => @pr.body }
      details["author"] = @pr.user&.login
      details["base"] = @pr.base.ref
      details["draft"] = @pr.draft
      details
    end

    def ci_state(runs, statuses)
      results = runs.map { |run| run.status == "completed" ? run.conclusion : "pending" } + statuses.map(&:state)
      return "unknown" if results.empty?
      return "failure" if (results - %w[success neutral skipped pending queued in_progress]).any?

      (results - %w[success neutral skipped]).empty? ? "success" : "pending"
    end

    def reviews
      @resources.fetch("pull_request_review").sort_by { |review| review["submitted_at"].to_s }.each_with_object({}) do |review, states|
        login = review.dig("user", "login")
        state = review["state"].to_s.downcase
        states[login] = state if login && %w[approved changes_requested dismissed].include?(state)
      end
    end

    def last_comment
      comments = @resources.values.flatten.select { |item| item["body"].present? && timestamp(item) }
      latest = comments.max_by { |item| [ timestamp(item), item["id"].to_i ] }
      return unless latest

      { "author" => latest.dig("user", "login"), "body" => latest["body"] }
    end

    def timestamp(item)
      item["submitted_at"] || item["created_at"]
    end
  end
end
