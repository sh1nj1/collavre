require "test_helper"

class CollavreGithubToolCategoryRegistrationTest < ActiveSupport::TestCase
  test "github tools are grouped under the GitHub category" do
    assert_equal :github, Collavre::McpToolCategories.key_for("github_pr_diff")

    group = Collavre::McpToolCategories.group([ { name: "github_pr_details" } ]).first
    assert_equal I18n.t("collavre_github.tool_category"), group[:label]
  end

  test "the common pr tools belong to the core pull request category" do
    assert_equal :change_request, Collavre::McpToolCategories.key_for("pr_monitor")
  end
end
