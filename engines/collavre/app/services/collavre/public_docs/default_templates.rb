# frozen_string_literal: true

module Collavre
  module PublicDocs
    # The built-in layouts as Template Creatives everyone can read, so they can
    # be found and linked right after installation. They hold only the layout's
    # name: the Liquid ships with the app and is updated with it.
    module DefaultTemplates
      KEY = "seed_key"

      module_function

      # Idempotent. An existing template, even an edited or archived one, is
      # left as it is. The owner is a system account because an installation may
      # have no administrator yet.
      def seed!
        owner = Channel.bot_user
        TemplateSource::BUILT_IN.each do |name|
          key = "public_docs_#{name}"
          next if Creative.where(user: owner).where("data ->> '#{KEY}' = ?", key).exists?

          create!(name.capitalize, key, owner)
        end
      end

      def create!(title, key, owner)
        Creative.transaction do
          data = { "kind" => "template", KEY => key, SampleData::KEY => samples }
          template = Creative.create!(user: owner, description: title, data: data)
          CreativeShare.create!(creative: template, user: nil, permission: :read)
        end
      end

      def samples
        Languages::CODES.index_with { |code| I18n.with_locale(code) { SampleData.built_in } }
      end
    end
  end
end
