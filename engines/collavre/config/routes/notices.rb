# Inline hint dismissals (User#dismissed_notices)
post "/notices/:key/dismiss", to: "notices#dismiss", as: :dismiss_notice
delete "/notices", to: "notices#restore_all", as: :restore_notices

# Notice bar: announcements, feature guides and onboarding missions (UserNotice)
resources :user_notices, only: [ :index ], param: :key, constraints: { key: /[a-z0-9_]+/ } do
  member do
    post :dismiss
    post :snooze
    post :complete
    post :restore
  end
end

# Explicitly restart only the current user's onboarding missions.
resource :onboarding_replay, only: :create

# What in the inbox still needs the signed-in user: list, count and settling.
resources :inbox_attentions, only: [ :index ] do
  post :read_visible, on: :collection
  get :ordinary, on: :collection
  get :count, on: :collection
  member do
    patch :resolve
    patch :reopen
    patch :snooze
  end
end

# Conversation discovery and reviewed updates from the personal Inbox.
resources :inbox_routes, only: %i[create update]
resources :inbox_suggestions, only: :create
resources :inbox_conclusions, only: %i[index show update]
