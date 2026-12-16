# frozen_string_literal: true

module Collavre
  # A pull request recorded in Collavre itself, for repositories with no hosting
  # service behind them (a plain local git repository). The repository lives
  # where the agent runs, which the server usually cannot reach, so the diff and
  # commit list are a snapshot the author uploads with pr_create and refreshes
  # by calling it again.
  class ChangeRequest < ApplicationRecord
    self.table_name = "change_requests"

    STATES = %w[open merged closed_without_merge].freeze
    MAX_DIFF_LENGTH = 1_000_000

    belongs_to :creative, class_name: "Collavre::Creative"
    belongs_to :author, class_name: Collavre.configuration.user_class_name, optional: true
    belongs_to :merged_by, class_name: Collavre.configuration.user_class_name, optional: true

    validates :repository, :base_branch, :head_branch, :title, presence: true, length: { maximum: 255 }
    validates :state, inclusion: { in: STATES }
    validates :diff, length: { maximum: MAX_DIFF_LENGTH }
    validate :head_differs_from_base

    scope :open, -> { where(state: "open") }

    def number
      id
    end

    def open?
      state == "open"
    end

    def path
      Collavre::Engine.routes.url_helpers.change_request_path(self)
    end

    def channels
      Collavre::LocalPrChannel.where(pr_number: id, repo_full_name: repository)
    end

    # The record is the source of truth for a local pull request, so every
    # topic chip following it moves to the same state with it. Asking for the
    # state it is already in only brings stale chips back in line: who merged
    # it, when, and the merge commit stay as first recorded.
    #
    # The row is locked and reloaded first, so the comparison is against the
    # state in the database rather than the one this instance was loaded with,
    # and the lock is held until the chips have followed: two overlapping
    # requests cannot leave the chips and the record disagreeing.
    def transition_to!(new_state, merged_by: nil, merge_commit_sha: nil)
      with_lock do
        unless new_state == state
          update!(state: new_state, **lifecycle_attributes(new_state, merged_by, merge_commit_sha))
        end
        sync_channels!
      end
    end

    # A chip the user dismissed is left alone, so a later merge does not post
    # into a topic that stopped following the pull request.
    def sync_channels!
      channels.not_dismissed.find_each do |channel|
        Collavre::ChangeRequests::ChannelStateUpdater.call(channel: channel, state: state)
      end
    end

    private

    def lifecycle_attributes(new_state, merged_by, merge_commit_sha)
      case new_state
      when "merged"
        { merged_at: Time.current, closed_at: nil, merged_by: merged_by, merge_commit_sha: merge_commit_sha }
      when "closed_without_merge"
        { closed_at: Time.current, merged_at: nil, merged_by: nil, merge_commit_sha: nil }
      else
        { closed_at: nil, merged_at: nil, merged_by: nil, merge_commit_sha: nil }
      end
    end

    def head_differs_from_base
      errors.add(:head_branch, :invalid) if head_branch.present? && head_branch == base_branch
    end
  end
end
