resources :attachments, :file_drops, only: [ :create ], module: :creatives
resources :ppt_previews, only: :show, module: :creatives
# Topic loop runs share this nesting (drawn here to keep routes.rb flat).
draw :creative_loop_runs
resource :template_preview, only: :show, module: :creatives
resource :template_view, only: :show, module: :creatives do
  get :search
end
