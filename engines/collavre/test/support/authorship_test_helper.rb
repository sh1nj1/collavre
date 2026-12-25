# frozen_string_literal: true

module AuthorshipTestHelper
  # [source, authored_by_id, source_task_id] of the comment's authorship record.
  def authorship_values(comment)
    comment.authorship&.then { |record| [ record.source, record.authored_by_id, record.source_task_id ] }
  end
end
