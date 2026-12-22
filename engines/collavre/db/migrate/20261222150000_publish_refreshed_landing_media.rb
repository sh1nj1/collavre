# frozen_string_literal: true

class PublishRefreshedLandingMedia < ActiveRecord::Migration[8.0]
  def up
    Collavre::PublicAssetAllowlist.publish!(Collavre::PublicAssetAllowlist.landing_signed_ids)
  end

  def down
    # Keep published links working for cached landing pages.
  end
end
