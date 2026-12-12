# Topics of a creative's chat (drawn inside `resources :creatives`).
resources :topics, only: [ :index, :create, :update, :destroy ] do
  collection do
    post :reorder
    get :next_name
  end
  member do
    %i[token_usage channel_chips].each { |action| get action }
    patch :move
    patch :archive
    patch :unarchive
    patch :set_primary_agent
  end
end

# Sub-topics: start one from a message (create), and the pinned original
# message shown above a sub-topic's chat (show).
resources :sub_topics, only: [ :create, :show ]
