# frozen_string_literal: true

module Collavre
  module Admin
    class SettingsController < ApplicationController
      before_action :require_system_admin!

      before_action :load_section, only: %i[index update]

      def index
      end

      def uiux
        @default_light_theme_id = SystemSetting.default_light_theme_id
        @default_dark_theme_id = SystemSetting.default_dark_theme_id
        @available_themes = Collavre::UserTheme.all.order(:name)
        @display_level = SystemSetting.display_level
        @completion_mark = SystemSetting.completion_mark
      end

      def update_uiux
        SystemSetting.transaction do
          light_theme_id = params[:default_light_theme_id].to_s.strip
          light_theme_setting = SystemSetting.find_or_initialize_by(key: "default_light_theme_id")
          light_theme_setting.value = light_theme_id.present? ? light_theme_id : nil
          light_theme_setting.save!

          dark_theme_id = params[:default_dark_theme_id].to_s.strip
          dark_theme_setting = SystemSetting.find_or_initialize_by(key: "default_dark_theme_id")
          dark_theme_setting.value = dark_theme_id.present? ? dark_theme_id : nil
          dark_theme_setting.save!

          # Creative display settings
          dl = params[:display_level].to_i
          dl = SystemSetting::DEFAULT_DISPLAY_LEVEL if dl < 1
          SystemSetting.find_or_initialize_by(key: "display_level").tap { |s| s.value = dl.to_s; s.save! }

          cm = params[:completion_mark].to_s
          SystemSetting.find_or_initialize_by(key: "completion_mark").tap { |s| s.value = cm; s.save! }
        end

        redirect_to collavre.admin_uiux_path, notice: t("admin.settings.updated")
      rescue ActiveRecord::RecordInvalid => e
        flash.now[:alert] = e.record.errors.full_messages.join(", ")
        @default_light_theme_id = params[:default_light_theme_id]
        @default_dark_theme_id = params[:default_dark_theme_id]
        @available_themes = Collavre::UserTheme.all.order(:name)
        @display_level = params[:display_level].to_i.positive? ? params[:display_level].to_i : SystemSetting::DEFAULT_DISPLAY_LEVEL
        @completion_mark = params[:completion_mark].to_s
        render :uiux, status: :unprocessable_entity
      end

      def update
        SystemSetting.transaction do
          @fields.each do |field|
            next unless params.key?(field.name)

            save_field(field, params[field.name])
          end
          validate_thresholds if @section == :ai
        end
        redirect_to request.path, notice: t("admin.settings.updated")
      rescue ActiveRecord::RecordInvalid => e
        flash.now[:alert] = e.record.errors.full_messages.join(", ")
        render :index, status: :unprocessable_entity
      end

      private

      def load_section
        @section = request.path_parameters.fetch(:section, "general").to_sym
        @fields = SystemSetting::Field.for(@section)
      end

      def save_field(field, input)
        return save_home_page_path(field.key, input) if field.type == :path

        value = normalize(field, input)
        return save_prompt(field, value) if field.type == :prompt

        SystemSetting.find_or_initialize_by(key: field.key).update!(value: value.to_s)
      end

      # Written only on a real change: updated_at is what tells session-backed
      # agents to take the system prompt again, and each change is logged.
      def save_prompt(field, value)
        setting = SystemSetting.find_or_initialize_by(key: field.key)
        previous = setting.value.to_s
        return if previous == value

        setting.update!(value: value)
        ActivityLog.create!(activity: "ai_agent_prompt_updated", user: Current.user,
                            log: { key: field.key, previous: previous, value: value })
      end

      def normalize(field, input)
        case field.type
        when :integer, :clamped, :strict then field.integer(input)
        when :boolean then input == "1"
        when :policy then input.presence_in(field.range) || field.current
        when :markers then Orchestration::LlmTier.normalize(input)
        when :text then input.to_s.strip
        else field.public_send(field.type, input)
        end
      end

      def validate_thresholds
        return unless params.key?(:screening_threshold) || params.key?(:screening_block_threshold)

        # Read the pending writes directly, before after_commit clears cached values.
        thresholds = SystemSetting.where(key: %w[screening_threshold screening_block_threshold]).pluck(:key, :value).to_h
        flagged = thresholds.fetch("screening_threshold", SystemSetting::DEFAULT_SCREENING_THRESHOLD).to_f
        blocked = thresholds.fetch("screening_block_threshold", SystemSetting::DEFAULT_SCREENING_BLOCK_THRESHOLD).to_f
        @fields.find { |field| field.key == :screening_threshold }.invalid!(:screening_invalid_thresholds) if flagged > blocked
      end

      def save_home_page_path(key, raw_value)
        input = raw_value.to_s.strip
        setting = SystemSetting.find_or_initialize_by(key: key)
        if input.present?
          normalized_path, error = validate_and_normalize_home_page_path(input)
          if error
            stub = SystemSetting.new(key: key)
            stub.errors.add(:base, error)
            raise ActiveRecord::RecordInvalid, stub
          end
          setting.value = normalized_path
        else
          setting.value = nil
        end
        setting.save!
      end

      def validate_and_normalize_home_page_path(value)
        path = value.to_s.strip

        if path.match?(%r{\A[a-z][a-z0-9+.-]*://}i)
          return [ nil, t("admin.settings.home_page_path_invalid_url") ]
        end

        path = path.split(/[?#]/).first
        path = "/#{path}" unless path.start_with?("/")
        path = path.gsub(%r{/+}, "/")
        return [ nil, nil ] if path == "/"

        begin
          route_info = Rails.application.routes.recognize_path(path, method: :get)

          if route_info[:format].present? && route_info[:format] != "html"
            return [ nil, t("admin.settings.home_page_path_not_html", path: path) ]
          end

          non_html_paths = %w[/service-worker /manifest /up]
          if non_html_paths.any? { |p| path.start_with?(p) }
            return [ nil, t("admin.settings.home_page_path_not_html", path: path) ]
          end
        rescue ActionController::RoutingError
          return [ nil, t("admin.settings.home_page_path_not_routable", path: path) ]
        end

        [ path, nil ]
      end
    end
  end
end
