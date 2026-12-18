# frozen_string_literal: true

module Collavre
  module Admin
    class PromptsController < ApplicationController
      before_action :require_system_admin!

      def show
        @section = :prompts
        @templates = InternalPrompt::TEMPLATES
        @values = SystemSetting.where(key: @templates.keys).pluck(:key, :value).to_h
      end

      def update
        key = params.expect(:key)
        template = InternalPrompt::TEMPLATES[key]
        return head :bad_request unless template && params[:value].is_a?(String)

        template.save!(params[:value])
        redirect_to collavre.admin_prompts_path(anchor: key), notice: t("admin.settings.updated")
      rescue ActiveRecord::RecordInvalid => e
        show
        @values[key] = params[:value]
        flash.now[:alert] = e.record.errors.full_messages.join(", ")
        render :show, status: :unprocessable_entity
      end
    end
  end
end
