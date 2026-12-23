module Collavre
  class WithdrawalRequest < ApplicationRecord
    self.table_name = "withdrawal_requests"

    belongs_to :user, class_name: "Collavre::User"

    # Only one of cancellation, hold or approval can claim a given request state.
    def approve!
      transaction do
        claimed = self.class.where(id: id, held_at: held_at).delete_all
        raise ActiveRecord::RecordNotFound unless claimed == 1

        user.destroy!
      end
    end
  end
end
