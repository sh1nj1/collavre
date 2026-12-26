module Collavre
  module Orchestration
    # Builds context for AI agents including:
    # - Agent identity
    # - Available collaborators from Creative permissions
    # - Organization hierarchy derived from permission levels
    # - Sender context for A2A communication
    #
    # Permission → Role mapping:
    # - admin:    escalation targets (supervisors)
    # - write:    peers (collaborators)
    # - feedback: reviewers
    # - read:     information sources only
    class AgentContextBuilder
      PERMISSION_ROLES = {
        "admin" => "escalation",    # Can escalate issues to
        "write" => "collaborator",  # Can collaborate with
        "feedback" => "reviewer",   # Can request reviews from
        "read" => "reference"       # Can request information from
      }.freeze

      def initialize(agent:, creative:, sender: nil, policy_resolver: nil)
        @agent = agent
        @creative = creative
        @sender = sender
        @policy_resolver = policy_resolver
      end

      def a2a_request?
        @sender && @sender["is_ai"] == true
      end

      # Returns hash suitable for Liquid template rendering
      def build
        result = {
          "agent" => build_agent_identity,
          "collaborators" => build_collaborators,
          "collaboration_guide" => build_collaboration_guide,
          "is_a2a" => a2a_request?
        }

        result["sender"] = @sender if @sender
        result
      end

      # Generates markdown-formatted collaboration section for system prompt
      def to_collaboration_prompt
        sections = []
        collab = collaboration_policy_config

        sections.concat(sender_sections(collab))

        collaborators = build_collaborators
        return sections.join("\n") if collaborators.empty?

        sections << I18n.t("collavre.ai_agent.collaboration.header")
        sections << ""

        # Group by role
        by_role = collaborators.group_by { |c| c["role"] }

        if by_role["escalation"]&.any?
          sections << I18n.t("collavre.ai_agent.collaboration.escalation_header")
          by_role["escalation"].each do |c|
            sections << "- @#{c['name']}: #{c['description']}"
          end
          sections << ""
        end

        if by_role["collaborator"]&.any?
          sections << I18n.t("collavre.ai_agent.collaboration.collaborator_header")
          by_role["collaborator"].each do |c|
            sections << "- @#{c['name']}: #{c['description']}"
          end
          sections << ""
        end

        if by_role["reviewer"]&.any?
          sections << I18n.t("collavre.ai_agent.collaboration.reviewer_header")
          by_role["reviewer"].each do |c|
            sections << "- @#{c['name']}: #{c['description']}"
          end
          sections << ""
        end

        if by_role["reference"]&.any?
          sections << I18n.t("collavre.ai_agent.collaboration.reference_header")
          by_role["reference"].each do |c|
            sections << "- @#{c['name']}: #{c['description']}"
          end
          sections << ""
        end

        sections << I18n.t("collavre.ai_agent.collaboration.rules_header")
        sections << (collab["mention_rule"] || InternalPrompt.fetch(:collaboration_mention_rule))
        sections << (collab["confidence_rule"] || InternalPrompt.fetch(:collaboration_confidence_rule))
        sections << (collab["escalation_rule"] || InternalPrompt.fetch(:collaboration_escalation_rule))
        sections << (collab["review_rule"] || InternalPrompt.fetch(:collaboration_review_rule))
        sections << ""

        sections.join("\n")
      end

      private

      # Who asked, and how to answer them: A2A request context for an agent
      # sender, a topic reply for a bot, or a report-back mention for a human.
      def sender_sections(collab)
        return [] unless @sender

        a2a = "collavre.ai_agent.a2a"
        lines = if a2a_request?
          [ I18n.t("#{a2a}.request_header"), "",
            InternalPrompt.fetch(:a2a_request_description, sender_name: @sender["name"], sender_type: @sender["type"]),
            collab["a2a_focus_instruction"] || InternalPrompt.fetch(:a2a_focus_instruction),
            collab["a2a_completion_instruction"] || InternalPrompt.fetch(:a2a_completion_instruction, sender_name: @sender["name"]),
            collab["a2a_followup_instruction"] || InternalPrompt.fetch(:a2a_followup_instruction) ]
        elsif @sender["type"] == "bot"
          [ InternalPrompt.fetch(:a2a_bot_completion_instruction) ]
        else
          [ InternalPrompt.fetch(:a2a_human_completion_instruction, sender_name: @sender["name"]) ]
        end
        lines + [ InternalPrompt.fetch(:a2a_attention_instruction), "" ]
      end

      def build_agent_identity
        {
          "id" => @agent.id,
          "name" => @agent.name,
          "display_name" => @agent.display_name,
          "type" => AgentTypeClassifier.classify(@agent)
        }
      end

      def build_collaborators
        return [] unless @creative

        # Get all AI agents with access to this creative tree
        agents = ai_agents_with_access
        AgentRuntimeState.preload_for(agents.map(&:first))
        channel_ids = agents.filter_map { |user, _| user.id if user.claude_channel_agent? }
        live_claude_agent_ids = AgentSubscription.live.where(agent_id: channel_ids).pluck(:agent_id).to_set

        agents.filter_map do |user, permission|
          next if user.id == @agent.id # Skip self
          next if user.agent_liveness_status(live_claude_agent_ids:) == :offline

          {
            "id" => user.id,
            "name" => user.name,
            "display_name" => user.display_name,
            "role" => PERMISSION_ROLES[permission] || "reference",
            "permission" => permission,
            "description" => extract_agent_description(user)
          }
        end
      end

      def ai_agents_with_access
        # Collect AI agents from creative and its ancestors
        creatives_to_check = [ @creative ] + @creative.ancestors.to_a

        agent_permissions = {}

        # Single query for all shares across the entire ancestor chain (fixes N+1)
        CreativeShare
          .where(creative_id: creatives_to_check.map(&:id))
          .includes(:user)
          .each do |share|
            user = share.user
            next unless user&.supports?(:chat)
            next if share.permission == "no_access"

            # Keep highest permission level
            current = agent_permissions[user]
            if current.nil? || permission_rank(share.permission) > permission_rank(current)
              agent_permissions[user] = share.permission
            end
          end

        agent_permissions.to_a
      end

      def permission_rank(permission)
        CreativeShare.permissions[permission.to_s] || 0
      end

      def extract_agent_description(user)
        return "AI Agent" unless user.created_by_id && user.created_by_id == @agent.created_by_id

        prompt = user.system_prompt.to_s
        # Extract first meaningful line or sentence
        first_line = prompt.lines.find { |l| l.strip.present? && !l.start_with?("#") }
        return "AI Agent" unless first_line

        # Truncate to reasonable length
        first_line.strip.truncate(100)
      end

      def build_collaboration_guide
        {
          "mention_format" => InternalPrompt.fetch(:collaboration_mention_rule),
          "escalation_hint" => InternalPrompt.fetch(:collaboration_escalation_rule),
          "review_hint" => InternalPrompt.fetch(:collaboration_review_rule)
        }
      end

      def collaboration_policy_config
        @policy_resolver&.collaboration_config || {}
      end
    end
  end
end
