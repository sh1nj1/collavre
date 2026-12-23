module CollavreTranslation
  class ChatPreference < Collavre::ApplicationRecord
    belongs_to :user, class_name: "Collavre::User"
    belongs_to :creative, class_name: "Collavre::Creative"

    MODES = { nil => "inherit", true => "on", false => "off" }.freeze

    def self.settings(user, creative, default: user.auto_translation_enabled?)
      ancestors = creative.ancestor_ids
      overrides = where(user: user, creative_id: [ creative.id ] + ancestors)
        .pluck(:creative_id, :enabled).to_h
      local = overrides.delete(creative.id)
      nearest = ancestors.find { |id| overrides.key?(id) }
      inherited = overrides.fetch(nearest, default)
      { mode: MODES.fetch(local),
        inherited: inherited, enabled: local.nil? ? inherited : local }
    end
  end
end
