require_relative "../../test_helper"

module CollavreGithub
  class RepositoryRenameTest < ActiveSupport::TestCase
    test "a missing destination does not acquire the repository lock" do
      service = RepositoryRename.new(webhook_secret: nil, channel_in_scope: ->(*) { flunk })
      RepositoryProvisioningLock.stub(:with_repository_name_lock, ->(*) { flunk }) do
        assert_nil service.call("repository" => { "id" => 42 })
      end
    end
  end
end
