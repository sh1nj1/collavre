class AddQuestionCardToComments < ActiveRecord::Migration[8.1]
  def change
    add_column :comments, :question_card, :json
  end
end
