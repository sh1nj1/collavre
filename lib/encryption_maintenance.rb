# frozen_string_literal: true

# Backs the `encryption:verify` and `encryption:reencrypt` rake tasks.
#
# `config/initializers/active_record_encryption.rb` makes failed decryption
# return nil instead of raising. Writing that nil back would erase the stored
# ciphertext, so a column that holds data but reads as nil is unreadable here.
module EncryptionMaintenance
  module_function

  # Every model that owns a table with encrypted columns, across all engines.
  def models
    Rails.application.eager_load!
    ActiveRecord::Base.descendants.select do |model|
      model.name && !model.abstract_class? && model.base_class? &&
        model.encrypted_attributes.present? && model.table_exists?
    end.sort_by(&:name)
  end

  def unreadable_attributes(record)
    record.class.encrypted_attributes.select do |attribute|
      record.read_attribute_before_type_cast(attribute).present? && record[attribute].nil?
    end
  end

  # Returns the unreadable attributes; a record with any is left untouched.
  def reencrypt(record)
    unreadable = unreadable_attributes(record)
    record.encrypt if unreadable.empty?
    unreadable
  end

  # Walks every record, yielding it to a block that returns its unreadable
  # attributes. Returns [readable_count, error_messages].
  def each_result(models: self.models)
    readable = 0
    errors = []
    models.each do |model|
      model.unscoped.find_each do |record|
        unreadable = yield(record)
        unreadable.empty? ? readable += 1 : errors << "#{model.name}##{record.id}: cannot decrypt #{unreadable.join(', ')}"
      rescue StandardError => e
        errors << "#{model.name}##{record.id}: #{e.class}: #{e.message}"
      end
    end
    [ readable, errors ]
  end
end
