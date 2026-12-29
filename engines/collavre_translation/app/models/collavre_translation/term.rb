module CollavreTranslation
  class Term < Collavre::ApplicationRecord
    normalizes :ko, :en, with: ->(value) { value.strip }
    validates :ko, :en, presence: true, length: { maximum: 100 },
      uniqueness: { case_sensitive: false }, format: { without: /[\r\n]/ }

    after_save :reset_glossary
    after_destroy :reset_glossary

    private

    def reset_glossary
      Glossary.reset
    end
  end
end
