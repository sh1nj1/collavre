# frozen_string_literal: true

# A sub-topic is a topic that hangs off one message of another topic: the
# parent it is folded under in the topic bar, the message it discusses, and
# the passage of that message the user selected (nil for the whole message).
class AddSubTopicAnchorToTopics < ActiveRecord::Migration[8.1]
  def change
    add_reference :topics, :parent_topic, foreign_key: { to_table: :topics, on_delete: :nullify }
    add_reference :topics, :anchor_comment, foreign_key: { to_table: :comments, on_delete: :nullify }
    add_column :topics, :anchor_quote, :text
  end
end
