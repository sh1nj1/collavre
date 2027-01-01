module CollavreTranslation
  class Term < Collavre::ApplicationRecord
    has_many :labels, -> { order(:id) }, class_name: "TermLabel", inverse_of: :term, dependent: :destroy
    validates :labels, length: { minimum: 2 }
    validate :distinct_languages

    # Replace all rows together so languages can be swapped without transient conflicts.
    def replace_labels!(rows)
      with_lock do
        labels.delete_all
        rows.each { |row| labels.build(row) }
        save!
      end
    end

    private

    def distinct_languages
      locales = labels.map(&:locale)
      errors.add(:labels, :taken) unless locales.uniq.size == locales.size
    end
  end
end
