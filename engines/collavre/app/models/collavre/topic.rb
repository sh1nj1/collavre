module Collavre
  class Topic < ApplicationRecord
    self.table_name = "topics"

    belongs_to :creative, class_name: "Collavre::Creative"
    belongs_to :user, class_name: Collavre.configuration.user_class_name
    belongs_to :source_topic, class_name: "Collavre::Topic", optional: true
    belongs_to :primary_agent, class_name: Collavre.configuration.user_class_name, optional: true
    # A sub-topic discusses one message (anchor_comment) of its parent topic.
    # Both links are nullified rather than cascaded: losing the parent or the
    # message promotes the discussion to an ordinary topic instead of deleting it.
    belongs_to :parent_topic, class_name: "Collavre::Topic", optional: true
    belongs_to :anchor_comment, class_name: "Collavre::Comment", optional: true

    has_many :comments, class_name: "Collavre::Comment", dependent: :destroy
    has_many :channels, class_name: "Collavre::Channel", dependent: :destroy
    # Compress/merge snapshots capture a topic's comments as a restore point. The
    # comment_snapshots -> topics FK has no DB-level ON DELETE, so without this the
    # row blocks topic deletion (ActiveRecord::InvalidForeignKey -> 500). Once the
    # topic is gone the snapshot can no longer be restored into it, so :destroy.
    has_many :comment_snapshots, class_name: "Collavre::CommentSnapshot", dependent: :destroy
    has_many :loop_runs, class_name: "Collavre::LoopRun", dependent: :delete_all
    has_many :branches, class_name: "Collavre::Topic", foreign_key: :source_topic_id, dependent: :nullify
    has_many :sub_topics, class_name: "Collavre::Topic", foreign_key: :parent_topic_id, dependent: :nullify,
             inverse_of: :parent_topic
    has_many :user_creative_preferences_as_last_topic, class_name: "Collavre::UserCreativePreference",
             foreign_key: :last_topic_id, dependent: :nullify, inverse_of: :last_topic

    # The dependent nullify below clears a user's selected topic without going
    # through the preference controller. Advance the ordering token first so a
    # client can distinguish that deletion from an older empty preference.
    before_destroy :advance_last_topic_preference_revisions, prepend: true
    before_destroy :clear_loop, prepend: true

    # Set by Topics::TopicMove on the sub-topics it moves ahead of their parent.
    attr_accessor :moving_with_parent

    # --- Archive scopes ---
    scope :active, -> { where(archived_at: nil) }
    scope :archived, -> { where.not(archived_at: nil) }
    scope :history, -> { where(system_kind: "history") }

    validates :name, presence: true, uniqueness: { scope: :creative_id }
    validates :system_kind, inclusion: { in: %w[history attention] }, allow_nil: true

    before_create :set_default_position
    before_update :leave_sub_topic_family, if: :will_save_change_to_creative_id?
    after_create :keep_history_topic_last
    after_destroy_commit :broadcast_sub_topic_badge_removal, if: :sub_topic?
    after_update_commit :broadcast_left_family_badge_removal

    include SearchIndexable
    refreshes_search_index_on :name, :creative_id, events: [ :update ]

    default_scope { order(:position) }

    # Registry changes can invalidate ordinary pins without updating the user.
    # Session pins remain part of the session's identity and exclusive boundary.
    def effective_primary_agent(agent = primary_agent)
      return nil if agent && session_id.nil? && !agent.supports?(:chat)

      agent
    end

    # Sets or replaces the primary agent for this topic
    def set_primary_agent!(agent)
      update!(primary_agent: agent)
    end

    # A primary agent is an exclusive assignment: Matcher#match_by_primary_agent
    # routes ambient events to it alone and returns [] — silence, not a fallback
    # — when it cannot respond. Routing also requires :feedback on the creative,
    # so pinning an agent that lacks it would disable the topic outright: the
    # pinned agent is not permitted to answer, and every other agent is excluded
    # by the assignment. User.mentionable_for and the agent palette both surface
    # searchable agents regardless of creative access, so this is reachable from
    # plain drag-and-drop or `/topic "name" @agent:`, not just a crafted request.
    #
    # This deliberately mirrors the predicates Matcher applies before it will
    # route to a primary agent — #supports?(:chat), #has_creative_permission?, and
    # #eligible_in_inbox? — so "assignable" and "can respond" cannot drift
    # apart. Checking only the permission is not enough: registration grants a
    # Claude Channel agent inbox-wide :feedback, so it passes that check on
    # every inbox topic while Matcher confines it to its own session topic.
    # Pinning one on an ordinary inbox topic would therefore silence the topic
    # for everyone, and it is reachable by plain drag-and-drop (the agent is
    # created_by the user, so the palette lists it) or by `/topic "Main" @agent:`
    # (the inbox share puts it in User.mentionable_for regardless of searchable).
    #
    # Returns nil when assignable, otherwise a symbol naming the reason, so
    # callers can render a message that says which rule was hit.
    #
    # Deliberately NOT enforced inside #set_primary_agent!: SessionProvisioner
    # and Api::V1::AgentsController#register write the pin as session identity
    # before the inbox share exists, and must not be gated on it.
    def self.primary_agent_rejection(creative, agent, topic: nil)
      return :not_an_agent unless agent&.ai_user?
      return :chat_not_supported unless agent.supports?(:chat)
      return :no_creative_access unless creative&.has_permission?(agent, :feedback)

      # Mirror Matcher#eligible_in_inbox?
      return nil unless creative.inbox?
      return nil unless agent.claude_channel_agent?
      return nil if topic&.session_id.present? && topic.primary_agent_id == agent.id

      :session_agent_outside_session_topic
    end

    def self.primary_agent_assignable?(creative, agent, topic: nil)
      primary_agent_rejection(creative, agent, topic: topic).nil?
    end

    def archived?
      archived_at.present?
    end

    def archive!
      update!(archived_at: Time.current)
    end

    def unarchive!
      update!(archived_at: nil)
    end

    def read_only_feed?
      system_kind.present?
    end

    def read_only_message
      I18n.t(attention? ? "collavre.inbox_attention.read_only" : "collavre.creative_history.read_only")
    end

    def attention?
      system_kind == "attention"
    end

    def history?
      system_kind == "history"
    end

    def sub_topic?
      parent_topic_id.present?
    end

    private

    def broadcast_sub_topic_badge_removal(source = creative, topic_ids = [ id ])
      Turbo::StreamsChannel.broadcast_action_to(
        Collavre::CommentsChannel.broadcasting_for(source),
        action: :remove,
        targets: topic_ids.map { |topic_id| ".comment-sub-topic-badge[data-topic-id='#{topic_id}']" }.join(", ")
      )
    end

    # A badge still shown in the creative a sub-topic left opens nothing there,
    # whether it was detached or moved along with its parent.
    def broadcast_left_family_badge_removal
      source_id, topic_ids = @left_family
      @left_family = nil
      source = Creative.find_by(id: source_id) if topic_ids.present?
      broadcast_sub_topic_badge_removal(source, topic_ids) if source
    end

    # The topic's loop ends with it (its runs are then deleted). Locks follow
    # the loop writers' topic -> creative order.
    def clear_loop
      lock!
      LoopState.with_lock(creative, topic: self) { LoopState.clear!(creative, topic: self) }
    end

    def advance_last_topic_preference_revisions
      user_creative_preferences_as_last_topic.update_all(
        "last_topic_all_messages = FALSE, last_topic_revision = last_topic_revision + 1"
      )
    end

    # Parent and anchor links never cross creatives. Topics::TopicMove moves
    # sub-topics together with their parent, which keeps the links. Otherwise a
    # topic that changes creative leaves its parent, and any sub-topic it leaves
    # behind becomes an ordinary topic.
    def leave_sub_topic_family
      return @left_family = [ creative_id_was, [ id ] ] if moving_with_parent

      left_behind = sub_topics.where.not(creative_id: creative_id)
      @left_family = [ creative_id_was, sub_topic? ? [ id ] : left_behind.ids ]
      left_behind.update_all(parent_topic_id: nil, anchor_comment_id: nil)
      assign_attributes(parent_topic_id: nil, anchor_comment_id: nil)
    end

    def set_default_position
      return if position_changed? && position != 0

      self.position = (Topic.unscoped.where(creative_id: creative_id).maximum(:position) || -1) + 1
    end

    def keep_history_topic_last
      return if history?

      history = Topic.unscoped.find_by(creative_id: creative_id, system_kind: "history")
      history&.update_column(:position, position + 1) if history&.position.to_i <= position
    end
  end
end
