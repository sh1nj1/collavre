# frozen_string_literal: true

module Collavre
  class User
    # A failed-login lock expires and only guards the password; an administrator
    # lock guards every sign-in until it is lifted.
    module AccountLockout
      def locked?
        admin_locked? || failed_login_locked?
      end

      def admin_locked?
        admin_locked_at.present?
      end

      def failed_login_locked?
        locked_at.present? && locked_at > Collavre::SystemSetting.lockout_duration.ago
      end

      def lock_account!
        update_columns(admin_locked_at: Time.current)
        sessions.destroy_all
        ActionCable.server.remote_connections.where(current_user: self).disconnect
      end

      def unlock_account!
        update_columns(admin_locked_at: nil, locked_at: nil, failed_login_attempts: 0)
      end

      def record_failed_login!
        with_lock do
          attempts = failed_login_attempts.to_i + 1
          lock_time = attempts >= Collavre::SystemSetting.max_login_attempts ? Time.current : locked_at
          update_columns(failed_login_attempts: attempts, locked_at: lock_time)
        end
      end

      def reset_failed_login_attempts!
        update_column(:failed_login_attempts, 0) if failed_login_attempts.to_i > 0
      end

      def remaining_lockout_time
        return 0 unless failed_login_locked?
        ((locked_at + Collavre::SystemSetting.lockout_duration) - Time.current).to_i
      end
    end
  end
end
