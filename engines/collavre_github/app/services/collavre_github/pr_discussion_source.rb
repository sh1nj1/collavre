module CollavreGithub
  # Who posted a PR comment or review, and whether it may reach the AI: a
  # registered member is credited by name, and a bot the link's admin trusts
  # stays under the channel's name. Anyone else is shown without dispatch.
  class PrDiscussionSource
    def initialize(channel, resource, payload)
      @channel = channel
      @resource = resource
      @payload = payload
    end

    def member
      return unless original_post?

      RepositoryMembership.discussion_author(creative, @channel.repo_full_name, @resource.dig("user", "id"))
    end

    def trusted_bot?
      return false unless original_post?

      links = RepositoryMembership.links_for(creative)
        .where("LOWER(repository_full_name) = ?", @channel.repo_full_name.downcase)
      RepositoryLink.trusted_bot?(links, @resource["user"])
    end

    private

    def creative
      @channel.topic.creative
    end

    # An edit, or a delivery sent on someone else's behalf, is not the
    # author's own new post.
    def original_post?
      return false if @payload["sender"] && @payload.dig("sender", "id") != @resource.dig("user", "id")

      @resource["updated_at"].blank? || @resource["updated_at"] == @resource["created_at"]
    end
  end
end
