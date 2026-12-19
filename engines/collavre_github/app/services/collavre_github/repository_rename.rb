module CollavreGithub
  class RepositoryRename
    def initialize(webhook_secret:, channel_in_scope:)
      @webhook_secret = webhook_secret
      @channel_in_scope = channel_in_scope
    end

    # GitHub sends `repository.renamed` with the NEW `full_name` and only the
    # short name of the old one, so the previous full name has to be rebuilt
    # from the owner login. The id is matched too, and matters more: it is what
    # lets a link that was already backfilled be found even when its stored
    # name matches nothing in the payload.
    #
    # A link whose `repository_id` is still NULL cannot be repaired by this
    # handler. It is rejected before processing and requires the explicit
    # identity reattachment workflow.
    def call(payload)
      repo = payload["repository"] || {}
      new_full_name = (repo["full_name"] || repo[:full_name]).to_s
      return if new_full_name.blank?

      repo_id = repo["id"] || repo[:id]
      owner = repo.dig("owner", "login")
      from = payload.dig("changes", "repository", "name", "from")
      old_full_name = ("#{owner}/#{from}" if owner.present? && from.present?)

      CollavreGithub::RepositoryProvisioningLock.with_repository_name_lock(new_full_name) do
        CollavreGithub::RepositoryLink.transaction do
          synchronize_repository_rename!(
            repository_id: repo_id,
            old_full_name: old_full_name,
            new_full_name: new_full_name
          )
        end
      end
      Rails.logger.info("[CollavreGithub] repository renamed #{old_full_name.inspect} -> #{new_full_name}")
    end

    private

    def synchronize_repository_rename!(repository_id:, old_full_name:, new_full_name:)
      # An authenticated rename must never mutate every row carrying the old
      # name. GitHub allows that name to be reused by another repository after
      # the rename, and a delayed/redelivered event would otherwise capture the
      # new repository's links and channels too.
      #
      # ID-backed rows are authoritative. NULL-id rows require explicit
      # reattachment because older provisioners may have copied both their hook
      # registration and secret from an unrelated same-name repository.
      links = if repository_id.present?
        CollavreGithub::RepositoryLink.where(repository_id: repository_id).to_a
      else
        []
      end

      renamed_creative_ids = []
      stored_names_by_creative = Hash.new { |hash, key| hash[key] = [] }
      links.each do |link|
        stored_full_name = link.repository_full_name.to_s
        collision_resolution = resolve_repository_rename_collision(
          link: link,
          new_full_name: new_full_name,
          repository_id: repository_id
        )
        unless collision_resolution.nil?
          if collision_resolution
            renamed_creative_ids << link.creative_id
            stored_names_by_creative[stored_full_name.downcase] << link.creative_id
          end
          next
        end

        if link.repository_full_name == new_full_name &&
            link.repository_id.to_s == repository_id.to_s
          renamed_creative_ids << link.creative_id
          next
        end

        conflicting_link = CollavreGithub::RepositoryLink.identity_conflict_in_link_scope(
          creative: link.creative,
          full_name: new_full_name,
          repository_id: repository_id,
          excluding_id: link.id
        )
        if conflicting_link
          Rails.logger.warn(
            "[CollavreGithub] rename collision for link #{link.id}: #{new_full_name} in " \
            "creative #{link.creative_id} belongs to repository #{conflicting_link.repository_id.inspect}"
          )
          next
        end

        begin
          CollavreGithub::RepositoryLink.transaction(requires_new: true) do
            link.update_columns(repository_full_name: new_full_name, repository_id: repository_id)
          end
          renamed_creative_ids << link.creative_id
          stored_names_by_creative[stored_full_name.downcase] << link.creative_id
        rescue ActiveRecord::RecordNotUnique
          if resolve_repository_rename_collision(
            link: link,
            new_full_name: new_full_name,
            repository_id: repository_id
          )
            renamed_creative_ids << link.creative_id
            stored_names_by_creative[stored_full_name.downcase] << link.creative_id
          end
        end
      end

      if old_full_name
        stored_names_by_creative[old_full_name.downcase].concat(renamed_creative_ids)
      end
      stored_names_by_creative.each do |stored_name, creative_ids|
        rename_channels(stored_name, new_full_name, creative_ids.uniq, repository_id)
      end
    end

    def resolve_repository_rename_collision(link:, new_full_name:, repository_id:)
      collisions = CollavreGithub::RepositoryLink
        .where(creative_id: link.creative_id)
        .where.not(id: link.id)
        .where("LOWER(repository_full_name) = ?", new_full_name.downcase)
        .to_a
      return if collisions.empty?

      conflict = collisions.find { |candidate| candidate.repository_id.to_s != repository_id.to_s }
      if conflict
        Rails.logger.warn(
          "[CollavreGithub] rename collision for link #{link.id}: #{new_full_name} in " \
          "creative #{link.creative_id} belongs to repository #{conflict.repository_id.inspect}"
        )
        return false
      end

      survivor = if link.repository_full_name == new_full_name
        link
      else
        collisions.find { |candidate| candidate.repository_full_name == new_full_name } || collisions.first
      end
      ([ link ] + collisions).uniq.each do |candidate|
        next if candidate == survivor

        merge_repository_links!(obsolete: candidate, survivor: survivor)
      end
      survivor.update_columns(repository_full_name: new_full_name)
      true
    end

    # A delayed rename can meet a link that was already created under the new
    # name in the same creative. Leaving both rows behind would make every
    # subsequent ID lookup process that creative twice. Keep the new-name row,
    # align it with the secret that authenticated the delivery, preserve the
    # obsolete row's sync/registration state where the survivor has none, and
    # remove the duplicate.
    def merge_repository_links!(obsolete:, survivor:)
      survivor.webhook_secret = @webhook_secret
      survivor.absorb!(obsolete)
    end

    # Channels carry their own copy of the repo name (dispatch matches on it),
    # so renaming the links alone would leave every attached PR chip orphaned.
    def rename_channels(old_full_name, new_full_name, renamed_creative_ids, repository_id)
      old = old_full_name.downcase
      GithubPrChannel.find_each do |channel|
        next unless channel.repo_full_name.to_s.downcase == old
        next unless @channel_in_scope.call(
          channel,
          renamed_creative_ids,
          repository_id: repository_id
        )

        channel.synchronize_repository_name!(new_full_name)
      end
    end

    # How long a channel stays quiet after announcing a rejected delivery.
    # GitHub retries nothing, but a busy repository produces a steady stream of
    # events and every one of them fails the same way — without this the topic
    # would fill with identical warnings.
  end
end
