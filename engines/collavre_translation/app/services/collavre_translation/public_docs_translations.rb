module CollavreTranslation
  # Translates public documentation pages on the server, from the same cache
  # and under the same owner setting as the workspace
  # (Collavre::PublicDocs::Translations).
  class PublicDocsTranslations
    MAX_SEARCH_WORDS = 5
    SEARCH_BATCH = 200
    SEARCH_LIMIT = 50
    WAITING = %w[pending processing translating].freeze

    def translate(rows, locale, request:)
      rows = translatable(rows, locale)
      records = current_records(rows, locale)
      rows.each { |row| records[row.id] = start(row, records[row.id], locale) } if request
      html = rows.filter_map { |row| [ row.id, apply(row, records[row.id]) ] if records[row.id]&.status == "completed" }
      [ html.to_h, records.values.compact.count { |record| WAITING.include?(record.status) } ]
    end

    def search(scope, query, locale)
      words = query.downcase.split.first(MAX_SEARCH_WORDS)
      return [] if words.empty?

      candidates = completed(scope, locale)
      words.each do |word|
        pattern = "%#{Translation.sanitize_sql_like(word)}%"
        candidates = candidates.where("LOWER(content) LIKE ? ESCAPE '\\'", pattern)
      end
      ids = candidates.distinct.order(:translatable_id).pluck(:translatable_id)
      ids.each_slice(SEARCH_BATCH).lazy.flat_map { |batch| confirmed(scope.where(id: batch), words, locale) }
        .first(SEARCH_LIMIT)
    end

    private

    # Candidates may match through an older revision or the original text in
    # the record, so check the translation readers actually see.
    def confirmed(scope, words, locale)
      rows = translatable(scope.order(:id).to_a, locale)
      records = current_records(rows, locale)
      rows.select { |row| translated_text(records[row.id])&.then { |text| words.all? { |word| text.include?(word) } } }.map(&:id)
    end

    def translatable(rows, locale)
      return [] unless CollavreTranslation.enabled? && Translation::SUPPORTED_LOCALES.include?(locale)

      ContentTranslationPolicy.publicly_enabled(rows)
    end

    def completed(scope, locale)
      Translation.where(translatable_type: Collavre::Creative.polymorphic_name, translatable_id: scope.select(:id),
        target_locale: locale, status: "completed")
    end

    # Records of older revisions of a row do not count.
    def current_records(rows, locale)
      digests = rows.to_h { |row| [ row.id, Translation.digest(Translation.source(row)) ] }
      Translation.where(translatable_type: Collavre::Creative.polymorphic_name, translatable_id: digests.keys,
        target_locale: locale, source_digest: digests.values)
        .select { |record| digests[record.translatable_id] == record.source_digest }.index_by(&:translatable_id)
    end

    def start(row, record, locale)
      return record unless record.nil? || record.status == "pending" || record.stale_claim? || record.retry_due?
      return if record.nil? && already_in?(row, locale)

      Translation.request!(row, locale)
    end

    # Readers of the original language never wait for a job to find that out.
    def already_in?(row, locale)
      LanguageDetector.detect(HtmlTranslator.texts(Translation.source(row)).join(" ")) == locale
    end

    def apply(row, record)
      HtmlTranslator.apply(Translation.source(row), JSON.parse(record.content))
    end

    # The stored JSON also holds the original text and its own keys.
    def translated_text(record)
      JSON.parse(record.content).pluck("translated").join(" ").downcase if record&.status == "completed"
    end
  end
end
