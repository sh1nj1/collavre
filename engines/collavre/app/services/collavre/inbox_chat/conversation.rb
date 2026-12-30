# frozen_string_literal: true

module Collavre
  module InboxChat
    class Conversation
      class Conflict < StandardError; end

      def initialize(user, id)
        @user = user
        @inbox = user.inbox_creative
        @topic = Destinations.topics(@inbox.topics).find_by!(id: id, user: user)
      end

      def preview
        reviewed_revision = revision
        messages = @topic.comments.visible_to(@user).reorder(id: :desc).limit(40).to_a.reverse
        text = messages.reject(&:private?).map { |c| Search::SourceText.comment(c).first(150) }.join("\n")
        tokens = search_tokens(text)
        rows = Candidates.new(@user, tokens).call(exclude: @topic.id)
        Advisor.new(@user, topic: @topic).call(text, rows, categories: categories).merge(
          title_fallback: @topic.name, revision: reviewed_revision, summary_fallback: text.first(1200)
        )
      end

      def finish(params)
        Topic.transaction do
          lock_topics(params[:topic_id])
          @topic.lock!
          raise Conflict unless @topic.creative_id == @inbox.id && @topic.user_id == @user.id &&
            Destinations.topics(@inbox.topics).exists?(@topic.id) && params[:revision] == revision

          lock_creatives(params[:creative_id])
          if params[:creative_id].blank?
            destination = storage(params[:category])
            relocate(destination, params[:title])
          else
            transfer(params)
          end
        end
      end

      private

      # Comment creation locks its topic before updating the creative's counter,
      # so take every topic this touches, in id order, before any creative.
      def lock_topics(destination_id)
        topics = Topic.unscoped
        topics.where(id: [ @topic.id, destination_id.presence ].compact)
          .or(topics.where(parent_topic_id: @topic.id)).order(:id).lock.load
      end

      # TopicMove also locks its two creatives in id order.
      def lock_creatives(destination_id)
        Creative.where(id: [ @inbox.id, destination_id.presence ].compact).order(:id).lock.load
        @inbox.reload
      end

      def search_tokens(text)
        recent = text.downcase.scan(/[[:alnum:]]{2,40}/).reverse.uniq
        title = @topic.name.downcase.scan(/[[:alnum:]]{2,40}/)
        (recent.first(3) + title + recent).uniq.first(5)
      end

      def revision
        ActiveSupport::Digest.hexdigest([ @topic.cache_key_with_version,
          @topic.comments.reorder(:id).pluck(:id, :updated_at) ].to_json)
      end

      def transfer(params)
        target = Creative.active.lock.find(params[:creative_id])
        raise Conflict unless Destinations.valid?(@user, target, params[:version])
        return copy_summary(target, params) if params[:summary].present?
        raise Conflict if @topic.sub_topics.exists? || @topic.comments.visible_to(@user).count != @topic.comments.count

        if params[:topic_id].present?
          merge_into(target, params[:topic_id])
        else
          raise Conflict if target == @inbox
          relocate(target, params[:title])
        end
      end

      def merge_into(target, topic_id)
        destination = Destinations.topics(target.topics).lock.find(topic_id)
        raise Conflict if destination == @topic
        Topics::MoveBlocker.new(@topic).call
        CommentMoveService.new(creative: @inbox, user: @user).call(comment_ids: @topic.comments.ids, destination_topic: destination)
        @topic.archive!
        ActiveRecord.after_all_transactions_commit do
          TopicsChannel.broadcast_to(@inbox, action: "archived", topic: Topics::Serializer.call(@topic))
        end
        destination
      end

      def copy_summary(target, params)
        summary = params[:summary]
        raise Conflict unless summary.is_a?(String) && summary.size <= 1200

        destination = if params[:topic_id].present?
          Destinations.topics(target.topics).lock.find(params[:topic_id])
        else
          name = Topics::UniqueName.for(target, params[:title].to_s.squish.first(60).presence || @topic.name)
          target.topics.create!(user: @user, name: name)
        end
        destination.comments.create!(creative: target, user: @user, content: summary, skip_dispatch: true)
        destination
      end

      def relocate(target, title)
        name = Topics::UniqueName.for(target, title.to_s.squish.first(60).presence || @topic.name)
        effects = Topics::TopicMoveEffects.new(@topic, @inbox, target)
        Topics::TopicMove.new(topic: @topic, target_creative: target).call(after_commit: effects.method(:call)) do |topic|
          topic.name = name
        end
        @topic
      end

      def folders(parent, kind)
        parent.children.active.where(user: @user, origin_id: nil).where("data->>'inbox_folder' = ?", kind)
      end

      def categories
        root = folders(@inbox, "root").first
        root ? folders(root, "category").limit(30).map { |c| Search::SourceText.title(c) } : []
      end

      def storage(category)
        root = folder(@inbox, "root", I18n.t("collavre.inbox_chat.folder"))
        folder(root, "category", category.to_s.squish.first(24).presence || I18n.t("collavre.inbox_chat.general"))
      end

      def folder(parent, kind, name)
        scope = folders(parent, kind)
        description = ERB::Util.html_escape(name).to_s
        scope = scope.where(description: description) if kind == "category"
        folder = scope.first || Creative.create!(parent: parent, user: @user, description: description,
          data: { "inbox_folder" => kind })
        raise Conflict if (reader_ids(folder) - reader_ids(@inbox)).any?

        folder
      end

      # Folders inherit the inbox's shares (e.g. its onboarded agent), whose
      # holders can already read the conversation. A nil id is a public share.
      def reader_ids(creative)
        creative.all_shared_users(:read).map(&:user_id) - [ @user.id ]
      end
    end
  end
end
