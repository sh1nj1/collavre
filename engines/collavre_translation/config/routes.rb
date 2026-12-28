CollavreTranslation::Engine.routes.draw do
  resources :terms, path: "admin/terms", only: %i[index create update destroy]
  resources :creatives, only: [] do
    resource :chat_preference, only: [ :show, :update ]
    resource :translation, only: [ :show, :create ], controller: :creative_translations
  end
  resources :comments, only: [] do
    resource :translation, only: [ :show, :create ]
  end
end
