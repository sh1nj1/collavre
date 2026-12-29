scope "/admin", as: :admin do
  resource :prompts, only: [ :show, :update ], controller: "admin/prompts"
  get "/", to: "admin/settings#index", as: :settings
  patch "/", to: "admin/settings#update"
  %w[security ai performance].each do |section|
    get "/#{section}", to: "admin/settings#index", as: section, defaults: { section: section }
    patch "/#{section}", to: "admin/settings#update", defaults: { section: section }
  end
  get "/uiux", to: "admin/settings#uiux", as: :uiux
  patch "/uiux", to: "admin/settings#update_uiux"
  resource :orchestration, only: [ :show, :update ], controller: "admin/orchestration"

  resources :integrations, only: [ :index ], param: :key, controller: "admin/integrations" do
    collection do
      patch :bulk_update
    end
    member do
      delete :reset
    end
  end
end
