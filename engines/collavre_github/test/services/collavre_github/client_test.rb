require_relative "../../test_helper"

module CollavreGithub
  class ClientTest < ActiveSupport::TestCase
    REPO_URL = "https://api.github.com/repos/owner/repo"

    setup { @client = Client.new(create_github_account(create_user(email: "gh-client@example.com"))) }

    test "tree_snapshot tells an empty repository from a failed read" do
      stub_github(409, "Git Repository is empty.")
      snapshot = @client.tree_snapshot("owner/repo", "main")
      assert_equal [], snapshot.entries
      assert_not snapshot.complete?, "polling must not treat it as every file removed"

      stub_github(503, "down")
      assert_nil @client.tree_snapshot("owner/repo", "main")
    end

    test "file_content! raises on failure and returns nil only for a missing file" do
      file = stub_request(:get, "#{REPO_URL}/contents/a.md?ref=main")

      file.to_return(status: 404)
      assert_nil @client.file_content!("owner/repo", "a.md", ref: "main")

      file.to_return(status: 503)
      assert_raises(Octokit::ServerError) { @client.file_content!("owner/repo", "a.md", ref: "main") }
      assert_nil @client.file_content("owner/repo", "a.md", ref: "main")
    end

    private

    def stub_github(status, message)
      stub_request(:get, "#{REPO_URL}/git/refs/heads/main")
        .to_return(status: status, body: { message: message }.to_json, headers: { "Content-Type" => "application/json" })
    end
  end
end
