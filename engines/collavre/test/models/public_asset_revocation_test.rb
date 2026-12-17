require "test_helper"

class PublicAssetRevocationTest < ActiveJob::TestCase
  setup do
    @owner = users(:one)
    @shared_user = users(:two)
    @root = Creative.create!(user: @owner, description: "Root", progress: 0.0)
    @child = Creative.create!(user: @owner, description: "Child", progress: 0.0, parent: @root)
    @grandchild = Creative.create!(user: @owner, description: "Grandchild", progress: 0.0, parent: @child)

    # Clear any queued jobs from setup callbacks
    clear_enqueued_jobs
  end

  def count_public_asset_flushes
    count = 0
    Collavre::CdnInvalidation.stub(:invalidate_all_public_assets, -> { count += 1 }) { yield }
    count
  end

  test "removing a public share flushes public assets from the CDN" do
    share = perform_enqueued_jobs { CreativeShare.create!(creative: @root, user: nil, permission: :read) }

    flushes = count_public_asset_flushes do
      share.destroy!
    end

    assert_equal 1, flushes
  end

  test "removing a user share does not flush the CDN" do
    share = perform_enqueued_jobs { CreativeShare.create!(creative: @root, user: @shared_user, permission: :read) }

    flushes = count_public_asset_flushes do
      share.destroy!
    end

    assert_equal 0, flushes
  end

  test "removing a public share of a deleted creative still flushes the CDN" do
    flushes = count_public_asset_flushes do
      CreativeShare.create!(creative: @root, permission: :read)
      @root.destroy!
    end

    assert_equal 1, flushes
  end

  test "downgrading a public share to no_access flushes the CDN, other public updates do not" do
    share = perform_enqueued_jobs { CreativeShare.create!(creative: @root, user: nil, permission: :read) }

    flushes = count_public_asset_flushes do
      share.update!(permission: :feedback)
      share.update!(permission: :no_access)
    end

    assert_equal 1, flushes
  end
  test "moving a public share away from its subtree flushes the CDN" do
    other = Creative.create!(user: @owner, description: "Other", progress: 0.0)
    share = perform_enqueued_jobs { CreativeShare.create!(creative: @child, user: nil, permission: :read) }

    flushes = count_public_asset_flushes do
      perform_enqueued_jobs { share.update!(creative: other) }
    end

    assert_equal 1, flushes
    refute @child.publicly_readable?
  end

  test "reassigning a public share to a user flushes the CDN" do
    share = perform_enqueued_jobs { CreativeShare.create!(creative: @root, user: nil, permission: :read) }

    flushes = count_public_asset_flushes do
      perform_enqueued_jobs { share.update!(user: @shared_user) }
    end

    assert_equal 1, flushes
  end

  test "moving a user share does not flush the CDN" do
    other = Creative.create!(user: @owner, description: "Other", progress: 0.0)
    user_share = perform_enqueued_jobs { CreativeShare.create!(creative: @child, user: @shared_user, permission: :read) }

    flushes = count_public_asset_flushes do
      perform_enqueued_jobs { user_share.update!(creative: other) }
    end

    assert_equal 0, flushes
  end

  test "moving a publicly readable creative flushes the CDN, a private one does not" do
    other = Creative.create!(user: @owner, description: "Other", progress: 0.0)
    perform_enqueued_jobs { CreativeShare.create!(creative: @root, user: nil, permission: :read) }
    private_root = Creative.create!(user: @owner, description: "Private", progress: 0.0)
    private_child = Creative.create!(user: @owner, description: "Private child", progress: 0.0, parent: private_root)

    public_move = count_public_asset_flushes { perform_enqueued_jobs { @child.update!(parent: other) } }
    private_move = count_public_asset_flushes { perform_enqueued_jobs { private_child.update!(parent: other) } }

    assert_equal 1, public_move
    assert_equal 0, private_move
    refute @child.reload.publicly_readable?
  end

  test "an approved replay moving a public creative still flushes the CDN" do
    other = Creative.create!(user: @owner, description: "Other", progress: 0.0)
    perform_enqueued_jobs { CreativeShare.create!(creative: @root, user: nil, permission: :read) }

    flushes = count_public_asset_flushes do
      perform_enqueued_jobs do
        Current.set(authoritative_permissions: true) { @child.update!(parent: other) }
      end
    end

    assert_equal 1, flushes
    refute @child.reload.publicly_readable?
  end
end
