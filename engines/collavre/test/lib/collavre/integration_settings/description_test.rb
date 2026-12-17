require "test_helper"

module Collavre
  module IntegrationSettings
    class DescriptionTest < ActiveSupport::TestCase
      test "every admin-visible key has a nonblank English and Korean description without fallback" do
        visible = Registry.instance.all.reject { |definition| definition.admin_visible == false }
        assert_not_empty visible
        visible.each do |definition|
          %i[en ko].each do |locale|
            key = "collavre.admin.integrations.descriptions.#{definition.key}"
            description = I18n.t!(key, locale: locale, fallback: false)
            assert description.is_a?(String) && description.present?, "Missing #{locale}.#{key}"
          end
        end
      end
    end
  end
end
