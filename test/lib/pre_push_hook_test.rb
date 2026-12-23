require "test_helper"
require "open3"
require "tmpdir"

class PrePushHookTest < ActiveSupport::TestCase
  setup do
    @repo = File.realpath(Dir.mktmpdir)
    FileUtils.mkdir_p(%w[bin script engines/demo/app].map { |dir| File.join(@repo, dir) })
    File.write(File.join(@repo, "script/check-i18n.rb"), "")
    File.write(File.join(@repo, "engines/demo/app/a.rb"), "x = 1\n")
    stub_rubocop("true")
    git("init", "-q", "-b", "main")
    commit
  end

  teardown { FileUtils.remove_entry(@repo) }

  test "passes when RuboCop leaves the files alone" do
    output, status = push

    assert status.success?, output
  end

  test "stops when RuboCop rewrote files that are being pushed" do
    stub_rubocop("echo 'x = 2' > engines/demo/app/a.rb")
    commit

    output, status = push

    assert_not status.success?
    assert_includes output, "Commit the corrections and push again"
  end

  test "finds debug statements inside engines" do
    File.write(File.join(@repo, "engines/demo/app/a.rb"), "binding.irb\n")
    commit

    output, status = push

    assert_not status.success?
    assert_includes output, "Found debug statements"
  end

  private

  def push
    sha = git("rev-parse", "HEAD").strip
    empty_tree = git("hash-object", "-t", "tree", "/dev/null").strip
    Open3.capture2e(
      { "PRE_PUSH_BASE_REF" => empty_tree }, "bash", Rails.root.join(".githooks/pre-push").to_s, "origin", "url",
      stdin_data: "refs/heads/main #{sha} refs/heads/main #{'0' * 40}\n", chdir: @repo
    )
  end

  def stub_rubocop(fix)
    path = File.join(@repo, "bin/rubocop")
    File.write(path, <<~SH)
      #!/bin/bash
      if [ "$1" = "--list-target-files" ]; then echo engines/demo/app/a.rb; exit; fi
      #{fix}
    SH
    FileUtils.chmod(0o755, path)
  end

  def commit
    git("add", ".")
    git("-c", "user.name=t", "-c", "user.email=t@example.com", "commit", "-q", "-m", "change")
  end

  def git(*args)
    output, status = Open3.capture2e("git", *args, chdir: @repo)
    assert status.success?, output
    output
  end
end
