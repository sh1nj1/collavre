module Collavre
  # A user's pending account-deletion request, if any. The row is removed by
  # WithdrawalRequest#approve! or by the FK cascade when the user is deleted.
  module Withdrawable
    extend ActiveSupport::Concern

    included do
      has_one :withdrawal_request, class_name: "Collavre::WithdrawalRequest"
    end
  end
end
