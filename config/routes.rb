Rails.application.routes.draw do
  resource :session
  resources :image_uploads, only: :create
  resources :passwords, param: :token
  resources :users, only: %i[new create]
  get :settings, to: 'settings/account#show'
  namespace :settings do
    # Each preference is a section of the single settings page; the old standalone GETs redirect there.
    %w[appearance team_order time_zone home_page].each do |section|
      get section, to: redirect("/settings?section=#{section}")
      patch section, to: "#{section}#update"
    end
    resources :sidebar_groups, only: %i[create update destroy]
  end
  resources :workspaces, only: [] do
    resource :github_installation, only: %i[show new destroy], controller: 'workspace_github_installations' do
      get :callback, on: :collection
    end
    namespace :settings do
      resource :hourglass_integration,
               only: %i[show update destroy],
               controller: 'hourglass_integrations' do
        post :test_webhook
        post :add_team
        delete :remove_team
      end
    end
  end

  resources :teams, only: %i[new create show edit update] do
    member do
      get :confirm_archive
      delete :archive
    end
    resource :display_preference, only: %i[update]
    resource :export, only: %i[show create], controller: 'team_exports'
    # GitHub repositories management
    resources :github_repositories, only: %i[index create update destroy], controller: 'team_github_repositories'
    resources :labels, only: %i[index create update destroy]
    resources :lanes, only: %i[create update destroy]
    resources :recurring_issues, except: %i[show]
    resources :saved_views, only: %i[create update destroy]
    namespace :settings do
      resource :vektis_integration, only: %i[show update destroy], controller: 'vektis_integrations'
    end
    resources :projects do
      delete :purge_file, on: :member
      member do
        get :overview
        get :discussion
        get :activity
        get :card
      end
      resources :project_labels, only: %i[create destroy]
      resource :dependency_map, only: :show, controller: 'project_dependency_maps'
      resource :hourglass_channel_link,
               only: %i[new create destroy],
               controller: 'hourglass_channel_links' do
        get :channels, on: :collection
      end
      namespace :discussion do
        resources :comments, only: [:create] do
          member { post :push }
        end
      end
    end
    resource :roadmap, only: [:show], controller: 'roadmaps'
    resources :team_invitations, only: %i[index create destroy] do
      post :resend, on: :member
      delete :remove_member, on: :collection
    end
    resources :members, only: [], controller: 'team_members' do
      collection { get :search }
    end
    resources :memberships, only: [], controller: 'team_memberships' do
      collection do
        patch :promote
        patch :demote
        patch :transfer_ownership
      end
    end
    resources :issues do
      resource :move, only: %i[update], controller: 'issue_moves'
      resource :dependency_map, only: :show
      resources :comments, only: %i[create destroy]
      resources :issue_labels, only: %i[create destroy]
      resources :attachments, only: %i[destroy], controller: 'issue_attachments'
      resources :issue_dependencies, only: %i[create destroy] do
        collection do
          get :search
          post :bulk_create
        end
      end
      resources :sub_issues, only: %i[create destroy] do
        collection do
          get :search
          patch :parent
        end
      end
      resource :hourglass_thread_link,
               only: %i[new create destroy],
               controller: 'hourglass_thread_links'
      namespace :discussion do
        resources :comments, only: [:create], controller: 'issue_comments'
      end
      get :search, on: :collection
      get :card, on: :member
    end
  end

  resources :notifications, only: [:index] do
    member { patch :mark_as_read }
    collection { patch :mark_all_as_read }
  end

  # User-owned dashboards (not team-scoped)
  resources :dashboards, only: %i[index show create update destroy] do
    resources :groups, only: %i[create update destroy], controller: 'dashboard_groups' do
      patch :move, on: :member # params[:direction] = "up" | "down"
      patch :reorder, on: :collection # params[:ids] = every group id in display order
    end
  end

  # Token-based invitation acceptance (no auth required)
  resources :invitations, only: %i[show update], param: :token, controller: 'invitation_acceptances'

  # CSV Import
  resources :imports, only: %i[new create]

  # GitHub App Installation Callbacks
  get '/github/callback', to: 'workspace_github_installations#callback'

  # API
  namespace :api do
    namespace :v1 do
      get '/me', to: 'users#me'
      put '/me/home_page', to: 'users#update_home_page'
      patch '/me/sidebar_groups/:id', to: 'users#update_sidebar_group', as: :me_sidebar_group
      resources :dashboards, only: %i[index show create update destroy] do
        resources :groups, only: %i[create update destroy], controller: 'dashboard_groups' do
          patch :move, on: :member
          patch :reorder, on: :collection
        end
      end
      get '/users/by_email', to: 'users#by_email'
      get '/issues/by_identifier/:identifier',
          to: 'issues#by_identifier',
          constraints: { identifier: /[A-Z]+-\d+/ }
      post '/integrations/handshake', to: 'integrations#handshake'
      resources :direct_uploads, only: :create
      resources :hosts, only: %i[index create destroy] do
        put :state, on: :member, to: 'host_states#update'
      end
      resources :device_tokens, only: :create do
        post :exchange, on: :collection
      end
      resource :push_device, only: :update
      resource :current_token, path: 'tokens/current', only: :destroy
      get '/attachments/:id/download', to: 'attachment_downloads#show', as: :attachment_download
      resources :notifications, only: [:index] do
        member { patch :read }
        collection do
          patch :read_all
          get :unread_count
        end
      end
      resources :teams, only: [:index] do
        resources :issues, only: %i[index show create update destroy] do
          resources :issue_dependencies, only: %i[index create destroy], controller: 'issue_dependencies'
          resource :hierarchy, only: :show, controller: 'issue_hierarchies'
          resources :comments, only: %i[index create destroy] do
            delete 'attachments/:id', to: 'comments#destroy_attachment', as: :attachment
          end
          resources :decisions, only: %i[create destroy]
          get :activity, to: 'activity#index'
          resources :attachments, only: %i[create destroy]
          patch :move, on: :member
        end
        resources :lanes, only: [:index]
        resources :labels, only: %i[index create update destroy]
        resources :projects, only: %i[index show create update destroy] do
          resources :decisions, only: %i[create destroy]
          resources :comments, only: %i[index create], controller: 'project_comments' do
            delete 'attachments/:id', to: 'project_comments#destroy_attachment', as: :attachment
          end
          resources :attachments, only: %i[create destroy], controller: 'project_attachments'
          get :activity, to: 'project_activity#index'
        end
        get :deleted, to: 'deleted#index'
        resources :members, only: [:index]
        resources :comments, only: [:index], controller: 'team_comments'
        resources :recurring_issues, only: %i[index create update destroy]
        resources :saved_views, only: [:create]
      end
      resources :saved_views, only: %i[index update destroy]
      get :deleted, to: 'deleted#user_index'
    end
  end

  # API Token management (web UI)
  resources :api_tokens, path: 'api-tokens', only: %i[index new create destroy]

  # GitHub Webhooks
  namespace :webhooks do
    resource :github, only: [:create], controller: 'github'
    # Legacy workspace-addressed URL, kept only for Hourglass servers configured before webhooks were
    # addressed per integration. Resolves only when the workspace has exactly one active integration.
    post 'hourglass/:workspace_id', to: 'hourglass#create', as: :hourglass_legacy, constraints: { workspace_id: /\d+/ }
    post 'hourglass/:public_id', to: 'hourglass#create', as: :hourglass
  end

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  get 'up' => 'rails/health#show', as: :rails_health_check

  # Render dynamic PWA files from app/views/pwa/* (remember to link manifest in application.html.erb)
  # get "manifest" => "rails/pwa#manifest", as: :pwa_manifest
  # get "service-worker" => "rails/pwa#service_worker", as: :pwa_service_worker

  # Landing page
  get 'landing', to: 'landing#index'

  # Changelog / What's new
  get 'changelog', to: 'changelog#index'

  # Defines the root path route ("/")
  root to: redirect { |_params, request|
    # Check if user is authenticated by looking for session cookie
    session_id = request.cookie_jar.signed[:mtasks_session_id]
    session = session_id && Session.find_by(id: session_id)
    if session
      session.user.home_path(request.session[:current_team_id])
    else
      '/landing'
    end
  }
end
