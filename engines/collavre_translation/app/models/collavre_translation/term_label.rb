module CollavreTranslation
  class TermLabel < Collavre::ApplicationRecord
    belongs_to :term, inverse_of: :labels

    normalizes :locale, with: ->(value) { value.strip.downcase }
    normalizes :word, with: ->(value) { value.strip }
    validates :locale, format: { with: /\A[a-z]{2,3}(?:-[a-z0-9]{2,8})*\z/ }, length: { maximum: 35 }
    validates :word, presence: true, length: { maximum: 100 }, format: { without: /[\r\n]/ },
      uniqueness: { scope: :locale, case_sensitive: false }

    after_save { Glossary.reset }
    after_destroy { Glossary.reset }
  end
end
