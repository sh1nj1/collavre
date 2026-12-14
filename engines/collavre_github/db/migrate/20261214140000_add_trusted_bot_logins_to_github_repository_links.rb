class AddTrustedBotLoginsToGithubRepositoryLinks < ActiveRecord::Migration[8.1]
  def change
    add_column :github_repository_links, :trusted_bot_logins, :json, default: [], null: false
  end
end
