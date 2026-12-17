require "test_helper"
require "open3"

class InstallHooksTest < ActiveSupport::TestCase
  test "the pre-push hook installs from a linked worktree and respects custom hooks" do
    output, status = Open3.capture2e("bash", "script/test/install_hooks_test.sh", chdir: Rails.root)
    assert status.success?, output
  end
end
