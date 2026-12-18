# frozen_string_literal: true

require "test_helper"

module Collavre
  module AiAgent
    class GlobalPromptTest < ActiveSupport::TestCase
      setup do
        @user = users(:one)
        @agent = users(:ai_bot)
        @agent.update!(system_prompt: "You help.")
      end

      test "wrap leaves the parts alone when no slot is set" do
        assert_equal [ nil, "agent", nil ], GlobalPrompt.wrap([ "agent" ])

        SystemSetting.create!(key: "ai_agent_prompt_prefix", value: "")
        assert_equal [ nil, "agent", nil ], GlobalPrompt.wrap([ "agent" ])
      end

      test "wrap renders each slot through Liquid around the parts" do
        SystemSetting.create!(key: "ai_agent_prompt_prefix", value: "Company: {{ company }}\n")
        SystemSetting.create!(key: "ai_agent_prompt_suffix", value: "Experiment for {{ company }}")

        assert_equal [ "Company: VReRV", "agent", "tail", "Experiment for VReRV" ],
                     GlobalPrompt.wrap([ "agent", "tail" ], context: { company: "VReRV" })
      end

      test "the agent system prompt starts with the prefix and ends with the suffix" do
        SystemSetting.create!(key: "ai_agent_prompt_prefix", value: "Company knowledge")
        SystemSetting.create!(key: "ai_agent_prompt_suffix", value: "Experiment rule")
        task = Task.create!(name: "Prompt", agent: @agent, trigger_event_payload: {})

        assert_equal "Company knowledge\n\nYou help.\n\nExperiment rule",
                     AiAgentService.new(task).send(:render_system_prompt, {})
      end

      test "custom link instructions stay inside the global prompt slots" do
        InternalPrompt::TEMPLATES.fetch("prompt.links").save!("Custom link rule")
        SystemSetting.create!(key: "ai_agent_prompt_prefix", value: "Company knowledge")
        SystemSetting.create!(key: "ai_agent_prompt_suffix", value: "Experiment rule")
        task = Task.create!(name: "Prompt", agent: @agent, trigger_event_payload: {})
        service = AiAgentService.new(task)
        service.instance_variable_set(:@creative, Creative.new)

        prompt = service.send(:render_system_prompt, {})
        assert prompt.start_with?("Company knowledge\n\nYou help.")
        assert prompt.end_with?("Custom link rule\n\nExperiment rule")
      end

      test "a slot change after the agent's last reply flags the context as changed" do
        creative = Creative.create!(description: "<p>Work</p>", user: @user)
        comment = creative.comments.create!(content: "Question", user: @user)
        SystemSetting.create!(key: "ai_agent_prompt_suffix", value: "Old rule")
        creative.comments.create!(content: "Answer", user: @agent, topic_id: comment.topic_id)
        context = { "comment" => { "id" => comment.id, "content" => comment.content }, "creative" => { "id" => creative.id } }
        build = -> { MessageBuilder.new(agent: @agent.reload, context: context, original_comment: comment).build }
        @agent.update_columns(updated_at: 1.hour.ago)
        creative.update_columns(updated_at: 1.hour.ago)

        assert_not build.call[:context_changed]

        travel 1.minute do
          SystemSetting.find_by!(key: "ai_agent_prompt_suffix").update!(value: "New rule")
        end

        assert build.call[:context_changed]
      end
    end
  end
end
