require "test_helper"
require "open3"
require "tmpdir"

class SetupWorktreeTest < ActiveSupport::TestCase
  setup do
    @root = File.realpath(Dir.mktmpdir)
    @main = File.join(@root, "main")
    @linked = File.join(@root, "linked")
    @home = File.join(@root, "home")
    @stubs = File.join(@root, "stubs")
    FileUtils.mkdir_p([ @home, @stubs, File.join(@main, "bin") ])

    File.write(File.join(@main, ".shared-resources"), "")
    File.write(File.join(@main, "package.json"), "{}")
    File.write(File.join(@main, "mise.toml"), "")
    stub_command(File.join(@main, "bin/rails"), "echo rails $1")
    stub_command(File.join(@stubs, "bundle"), "echo bundle $1")
    stub_command(File.join(@stubs, "npm"), "echo npm $1")

    git("init", "-q", "-b", "main")
    git("add", ".")
    git("-c", "user.name=t", "-c", "user.email=t@example.com", "commit", "-q", "-m", "init")
    git("worktree", "add", "-q", "--detach", @linked)
  end

  teardown { FileUtils.remove_entry(@root) }

  test "reports completion when every step succeeds" do
    output, status = run_setup

    assert status.success?, output
    assert_includes output, "Worktree setup complete!"
  end

  test "names the failed steps instead of claiming completion" do
    stub_command(File.join(@linked, "bin/rails"), '[ "$1" != "db:seed" ]')

    output, status = run_setup

    assert_not status.success?
    assert_includes output, "Worktree setup incomplete — failed: db:seed"
    assert_not_includes output, "Worktree setup complete!"
  end

  test "runs steps through mise when it is installed" do
    FileUtils.mkdir_p(File.join(@home, ".local/bin"))
    stub_command(File.join(@home, ".local/bin/mise"), 'echo "via mise: $*"')

    output, status = run_setup

    assert status.success?, output
    assert_includes output, "via mise: exec -- bundle install"
    assert_includes output, "via mise: exec -- bin/rails db:prepare"
  end

  private

  def run_setup
    env = { "HOME" => @home, "PATH" => "#{@stubs}:/usr/bin:/bin" }
    Open3.capture2e(env, "bash", Rails.root.join("bin/setup_worktree").to_s, chdir: @linked)
  end

  def git(*args)
    output, status = Open3.capture2e("git", *args, chdir: @main)
    assert status.success?, output
  end

  def stub_command(path, body)
    File.write(path, "#!/bin/bash\n#{body}\n")
    FileUtils.chmod(0o755, path)
  end
end
