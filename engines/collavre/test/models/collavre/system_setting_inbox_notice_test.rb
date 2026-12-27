# frozen_string_literal: true

require "test_helper"

module Collavre
  class SystemSettingInboxNoticeTest < ActiveSupport::TestCase
    test "the inbox notice judge starts in trial and ignores unknown values" do
      assert_equal "trial", SystemSetting.inbox_notice_judge

      setting = SystemSetting.create!(key: "inbox_notice_judge", value: "enabled")
      assert_equal "enabled", SystemSetting.inbox_notice_judge

      setting.update!(value: "sometimes")
      assert_equal "trial", SystemSetting.inbox_notice_judge
    end
  end
end
