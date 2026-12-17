require "set"

module Collavre
  class Plan < Label
    validates :target_date, presence: true
    validate :start_date_not_after_target_date

    def self.readable_by(user)
      visible = Creatives::PermissionResolver.new(user).visible(Creative.all)
      plans = where(creative_id: visible.select(:id))
      user ? plans.or(where(owner_id: user.id)) : plans
    end

    def progress(_user = nil)
      tagged_ids = Tag.where(label_id: id).pluck(:creative_id)
      return 0 if tagged_ids.empty?

      root_ids = Creative.where(id: tagged_ids).map { |c| c.root.id }.uniq
      roots = Creative.where(id: root_ids)
      tagged_set = tagged_ids.to_set
      values = roots.map { |c| c.progress_for_plan(tagged_set) }.compact
      return 0 if values.empty?

      values.sum.to_f / values.size
    end

    # Delegate start_date to the associated creative's created_at
    def start_date
      creative&.created_at&.to_date
    end

    def start_date=(value)
      @invalid_start_date = false
      return if creative.nil? || value.blank?

      date = value.is_a?(Date) ? value : Date.parse(value.to_s)
      creative.update_column(:created_at, date.in_time_zone)
    rescue Date::Error
      @invalid_start_date = true
    end

    private

    def start_date_not_after_target_date
      return errors.add(:start_date, :invalid) if @invalid_start_date
      return if start_date.blank? || target_date.blank?

      return unless start_date > target_date

      errors.add(:start_date, :after_target)
    end
  end
end
