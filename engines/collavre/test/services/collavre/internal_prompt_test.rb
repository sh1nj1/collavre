# frozen_string_literal: true

require "test_helper"

class Collavre::InternalPromptTest < ActiveSupport::TestCase
  test "each configured template resolves at runtime and resets to the built-in text" do
    Collavre::InternalPrompt::TEMPLATES.each_value do |template|
      I18n.with_locale(template.locale || :en) do
        original = template.default
        variables = original.scan(Collavre::InternalPrompt::VARIABLE).flatten.map(&:to_sym).index_with("example")
        rendered = original.gsub(Collavre::InternalPrompt::VARIABLE, "example")
        template.save!("custom #{original}")
        assert_equal "custom #{rendered}", Collavre::InternalPrompt.fetch(template.name, **variables), template.key
        template.save!(original)
        assert_equal rendered, Collavre::InternalPrompt.fetch(template.name, **variables), template.key
      end
    end
  end

  test "loop prompts distinguish a reported result, a human dependency and pending work" do
    { status: %w[DONE BLOCKED CONTINUE], verify: %w[VERIFIED AWAITING_USER INCOMPLETE] }.each do |name, choices|
      prompt = Collavre::InternalPrompt.fetch(name)
      assert_equal choices, prompt.scan(/^- (\w+):/).flatten
      assert_includes prompt, "status tag alone is insufficient"
      assert_includes prompt, "running automated check"
    end
  end

  test "Kollavy uses administrator changes without reseeding or modifying other agents" do
    agent = Collavre::Kollavy.seed!
    Collavre::InternalPrompt::TEMPLATES.fetch("prompt.kollavy").save!("New guide")
    assert_equal "New guide", Collavre::InternalPrompt.for_agent(agent)
    assert_equal Collavre::Kollavy::SYSTEM_PROMPT, agent.reload.system_prompt
    user = users(:two)
    user.system_prompt = "Other"
    assert_equal "Other", Collavre::InternalPrompt.for_agent(user)
  end
end
