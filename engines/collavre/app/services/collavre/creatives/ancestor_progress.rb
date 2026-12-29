# frozen_string_literal: true

module Collavre
  module Creatives
    # The progress and control a page shows for each ancestor a subtree delete
    # affected, as of now and limited to what the user can read.
    class AncestorProgress
      def initialize(user)
        @user = user
        @permissions = PermissionFilter.new(user: user)
      end

      def call(ids)
        Creative.where(id: @permissions.readable_ids(ids)).map { |ancestor| entry(ancestor) }
      end

      private

      # A parent that lost its last visible child becomes toggleable, so a number
      # alone would leave its rollup percentage on screen. A link keeps its children
      # and its source on its origin.
      def entry(ancestor)
        progress = ancestor.progress || 0
        origin = ancestor.effective_origin
        children = origin.children.where(archived_at: nil).pluck(:id)
        control = I18n.with_locale(@user.locale.presence || I18n.default_locale) do
          ApplicationController.helpers.render_progress_control(
            ancestor, progress,
            has_children: @permissions.readable_ids(children).any?,
            can_write: ancestor.has_permission?(@user, :write) && !origin.read_only_source?
          )
        end
        { id: ancestor.id, progress: progress, progress_text: ancestor.send(:format_progress_text, progress, @user), progress_html: control }
      end
    end
  end
end
