# frozen_string_literal: true

module Collavre
  # One inbox notification the recipient has to act on (approve, answer, review,
  # pick up a workflow). Unlike an ordinary notification it does not go away when
  # it is read: it stays pending until it is resolved, on its own row, so the
  # comments table and the read pointers are left alone.
  class InboxAttention < ApplicationRecord
    self.table_name = "inbox_attentions"

    include Classification
    include AutoResolution
    include Broadcasting

    KINDS = %w[approval question review handoff login].freeze
    STATES = %w[pending snoozed done].freeze
    REPLY_KINDS = %w[question review handoff].freeze

    belongs_to :inbox_comment, class_name: "Collavre::Comment"
    belongs_to :recipient, class_name: Collavre.configuration.user_class_name
    belongs_to :source_comment, class_name: "Collavre::Comment", optional: true
    belongs_to :source_creative, class_name: "Collavre::Creative", optional: true
    belongs_to :source_topic, class_name: "Collavre::Topic", optional: true
    belongs_to :actor, class_name: Collavre.configuration.user_class_name, optional: true

    validates :kind, inclusion: { in: KINDS }
    validates :state, inclusion: { in: STATES }

    scope :for_recipient, ->(user) { where(recipient_id: user) }
    scope :of_kind, ->(kind) { kind.present? ? where(kind: kind) : all }
    scope :done, -> { where(state: "done") }
    scope :unresolved, -> { where(state: %w[pending snoozed]) }
    # A snooze expires by comparison at read time, so no job has to wake it up.
    scope :waiting, ->(now = Time.current) {
      where(state: "pending").or(where(state: "snoozed").where(snoozed_until: ..now))
    }
    scope :snoozed, ->(now = Time.current) {
      where(state: "snoozed").where("snoozed_until IS NULL OR snoozed_until > ?", now)
    }

    def self.waiting_count_for(user)
      return 0 unless user

      for_recipient(user).waiting.count
    end

    def waiting?(now = Time.current)
      state == "pending" || (state == "snoozed" && snoozed_until.present? && snoozed_until <= now)
    end

    def done?
      state == "done"
    end

    def resolve!(via:)
      update!(state: "done", resolved_at: Time.current, resolved_via: via.to_s, snoozed_until: nil)
    end

    def reopen!
      update!(state: "pending", resolved_at: nil, resolved_via: nil, snoozed_until: nil)
    end

    def snooze!(until_time)
      update!(state: "snoozed", snoozed_until: until_time)
    end
  end
end
