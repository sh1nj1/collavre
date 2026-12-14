class CreateGithubRepositoryMemberships < ActiveRecord::Migration[8.1]
  def change
    create_table :github_repository_memberships do |t|
      t.references :github_account, null: false, foreign_key: { on_delete: :cascade }
      t.references :github_repository_link, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.timestamps
      t.index [ :github_repository_link_id, :github_account_id ], unique: true, name: "idx_github_memberships_link_account"
    end
  end
end
