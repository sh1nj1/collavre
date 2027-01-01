unless CollavreTranslation::Term.exists?
  CollavreTranslation::Term.new.replace_labels!([ { locale: "ko", word: "콜라브" }, { locale: "en", word: "Collavre" } ])
end
