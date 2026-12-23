# frozen_string_literal: true

namespace :encryption do
  report = lambda do |label, count, errors|
    puts "#{label}: #{count}"
    puts "Errors: #{errors.size}"
    errors.each { |error| puts "  - #{error}" }
    exit 1 if errors.any?
  end

  desc "Re-encrypt all encrypted attributes with the current primary key (DRY_RUN=1 to only check)"
  task reencrypt: :environment do
    if ENV["DRY_RUN"].present?
      report.call("Records readable", *EncryptionMaintenance.each_result { |record| EncryptionMaintenance.unreadable_attributes(record) })
    else
      report.call("Records re-encrypted", *EncryptionMaintenance.each_result { |record| EncryptionMaintenance.reencrypt(record) })
    end
  end

  desc "Verify all encrypted attributes can be decrypted"
  task verify: :environment do
    report.call("Records readable", *EncryptionMaintenance.each_result { |record| EncryptionMaintenance.unreadable_attributes(record) })
  end
end
