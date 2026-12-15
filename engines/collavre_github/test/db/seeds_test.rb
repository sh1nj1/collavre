# frozen_string_literal: true

require_relative "../test_helper"

class CollavreGithub::SeedsTest < ActiveSupport::TestCase
  LEGACY_EMAIL = "github-pr-analyzer@collavre.local"

  test "GitHub seeds do not provision a default agent" do
    assert_no_difference -> { Collavre.user_class.count } do
      CollavreGithub::Engine.instance.load_seed
    end
  end

  test "GitHub seeds preserve a customized legacy account" do
    account = create_user(email: LEGACY_EMAIL, name: "Project reviewer")
    assert_no_changes -> { account.reload.attributes } do
      CollavreGithub::Engine.instance.load_seed
    end
  end
end
