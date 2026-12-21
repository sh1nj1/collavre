module Collavre
  class PermissionOptionsComponent < ViewComponent::Base
    PERMISSIONS = %w[admin write feedback read no_access].freeze

    def initialize(selected:)
      @selected = selected
    end

    def call
      options = PERMISSIONS.map { |key| [ I18n.t("collavre.contacts.org_chart.permissions.#{key}"), key ] }
      helpers.options_for_select(options, @selected)
    end
  end
end
