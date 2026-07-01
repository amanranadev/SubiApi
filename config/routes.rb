Rails.application.routes.draw do
  # Mount Swagger engines (only in development and staging)
  unless Rails.env.production?
    mount Rswag::Ui::Engine => "/api-docs"
    mount Rswag::Api::Engine => "/api-docs"
  end

  mount ActionCable.server => "/cable"

  # Team routes
  resources :teams, only: [ :index, :show, :update ]
  put "/teams/:team_id/members/:user_id/role", to: "teams#update_member_role"
  delete "/teams/:team_id/members/:user_id", to: "teams#destroy_member"

  # Team invitation routes
  resources :team_invitations, only: [ :create ]
  get "/team_invitations", to: "team_invitations#index"
  get "/team_invitations/:token", to: "team_invitations#show", as: :team_invitation
  post "/team_invitations/:token/accept", to: "team_invitations#accept"
  post "/team_invitations/:token/reject", to: "team_invitations#reject"
  post "/team_invitations/:id/resend", to: "team_invitations#resend"
  put "/team_invitations/:id", to: "team_invitations#update"
  delete "/team_invitations/:id/cancel", to: "team_invitations#cancel"


  # Devise routes (with custom path)
  devise_for :users,
             path: "api/auth",
             skip: [ :sessions, :registrations ],
             controllers: {
               passwords: "devise/passwords",
               omniauth_callbacks: "omniauth_callbacks"
             }

    # API routes
    # Authentication routes (custom implementation)
    post "/auth/login", to: "auth#login"
    post "/auth/signup", to: "auth#signup"
    post "/auth/google", to: "auth#google_token"  # Google ID token exchange for mobile
    get "/auth/profile", to: "auth#profile"
    delete "/auth/logout", to: "auth#logout"
    get "/auth/oauth_providers", to: "auth#oauth_providers"
    get "/auth/ical_url", to: "auth#ical_url"

    # Password reset routes
    post "/auth/password", to: "passwords#create"
    get "/auth/password/validate", to: "passwords#validate_token"
    put "/auth/password", to: "passwords#reset"

    # Password change routes (authenticated)
    post "/auth/change-password", to: "password_changes#create"
    get "/auth/password-strength", to: "password_changes#check_strength"



    # Client routes
    resources :clients

    # CADET extension templates
    resources :cadet_templates, only: [ :index, :create, :update ]
    post "/cadet_fill_reports", to: "cadet_fill_reports#create"
    get "/cadet_fills/resolve", to: "cadet_fills#resolve"

    # User routes
    resources :users
    patch "/users/:id/onboarding", to: "users#update_onboarding"
    get "/users/:id/ical_url", to: "users#ical_url"
    post "/users/:id/regenerate_ical_token", to: "users#regenerate_ical_token"

    # Admin routes
    get "/admin/users", to: "users#admin_dashboard"
    get "/admin/transactions", to: "transactions#admin_dashboard"

    # User emails routes
    get "/users/:user_id/emails", to: "user_emails#index"
    post "/users/:user_id/emails", to: "user_emails#create"
    put "/users/:user_id/emails/:id/promote", to: "user_emails#promote"
    delete "/user_emails/:id", to: "user_emails#destroy"
    get "/user-emails/:id", to: "user_emails#show"

    # User phone numbers routes
    get "/users/:user_id/phone_numbers", to: "user_phone_numbers#index"
    post "/users/:user_id/phone_numbers", to: "user_phone_numbers#create"
    delete "/user_phone_numbers/:id", to: "user_phone_numbers#destroy"
    get "/user-phone-numbers/:id", to: "user_phone_numbers#show"

    # Connected accounts routes
    get "/users/:user_id/connected_accounts", to: "connected_accounts#index"
    get "/connected_accounts/:id", to: "connected_accounts#show"
    delete "/connected_accounts/:id", to: "connected_accounts#destroy"

    # Google Calendar routes
    get "/google_calendars/events", to: "google_calendars#events"
    delete "/google_calendars/events/:event_id", to: "google_calendars#destroy_event"
    patch "/google_calendars/events/:event_id", to: "google_calendars#update_event"
    get "/google_calendars", to: "google_calendars#index"
    post "/google_calendars", to: "google_calendars#create"
    put "/google_calendars/select", to: "google_calendars#select"
    get "/google_calendars/check_access", to: "google_calendars#check_access"

    # Microsoft Calendar routes
    get "/microsoft_calendars", to: "microsoft_calendars#index"
    post "/microsoft_calendars", to: "microsoft_calendars#create"
    put "/microsoft_calendars/select", to: "microsoft_calendars#select"
    get "/microsoft_calendars/check_access", to: "microsoft_calendars#check_access"

    # Apple Calendar routes
    get "/apple_calendars", to: "apple_calendars#index"
    post "/apple_calendars", to: "apple_calendars#create"
    post "/apple_calendars/connect", to: "apple_calendars#connect"
    put "/apple_calendars/select", to: "apple_calendars#select"
    get "/apple_calendars/check_access", to: "apple_calendars#check_access"

    # User uploads with nested transaction analysis
    get "/user_uploads/pending", to: "user_uploads#pending"
    get "/user_uploads/by_filename/:filename", to: "user_uploads#by_filename"
    resources :user_uploads, only: [ :index, :show, :destroy ] do
      member do
        post :cancel
      end
      resource :transaction_analysis, only: [ :show, :create ], controller: "user_uploads/transaction_analyses"
    end

    # Transaction routes
    get "/transactions/inactive-listings", to: "transactions#get_all_inactive_listings"
    get "/transactions/filter", to: "transactions#filter"
    get "/transactions/user/:userId/form-transactions-due-dates", to: "transactions#get_form_transactions_due_dates_by_user"
    get "/transactions/user/:id", to: "transactions#get_user_transactions"
    get "/transactions/user/:id/tasks-urgent", to: "transactions#get_user_urgent_tasks"
    resources :transactions do
      resources :user_uploads, only: [ :create ], controller: "transactions/user_uploads"
    end
    get "/transactions/:id/tasks", to: "transactions#get_transaction_tasks"
    put "/transactions/:id/tasks/:task_id", to: "transactions#update_transaction_task"
    post "/transactions/:id/user_uploads", to: "transactions/user_uploads#create"
    post "/transactions/:transaction_id/user_uploads/:user_upload_id/reprocess", to: "transactions/reprocesses#create"

    # Timeline routes
    post "/timeline/:deal_id/trigger-date", to: "timeline#confirm_trigger_date"
    post "/tasks/:deal_id/complete", to: "timeline_tasks#complete"

    # Transaction task routes
    resources :transaction_tasks do
      resources :comments, only: [ :index, :create, :update, :destroy ]
    end
    patch "/transaction_tasks/:id/complete", to: "transaction_tasks#complete"

    # Checklist routes
    resources :checklists do
      member do
        post :duplicate
      end
    end

    # User chat routes
    resources :user_chats do
      member do
        post :send_message
      end
    end
    # Alternative route for messages endpoint
    post "/user_chats/:id/messages", to: "user_chats#send_message"

    # Message draft routes
    resources :message_drafts, only: [ :index, :show, :destroy ] do
      member do
        post :send_message
      end
    end

    # Escrow draft email routes
    post "/escrow_draft_emails", to: "escrow_draft_emails#create"

    # User notification preferences routes
    resources :user_notification_preferences, except: [ :new, :edit ] do
      collection do
        post :initialize_defaults
        put :bulk_update
      end
    end

    # Contact routes
    resources :contacts do
      member do
        patch :toggle_favorite
      end
      collection do
        post :import
        post :import_from_provider
        get :search
        get :search_provider
        get :stats
        post :ai_match
        get :ai_matches
      end
    end

    # Agent and Transaction Coordinator routes
    resources :agents, only: [ :index, :show, :create, :update, :destroy ]
    resources :transaction_coordinators, only: [ :index, :show, :create, :update, :destroy ]

    # Onboarding profiles route (for unified agent/TC profile creation during onboarding)
    resource :onboarding_profiles, only: [ :show, :create, :update ]

    # Notification trigger routes
    resources :teams, only: [] do
      resources :notification_triggers, only: [ :index, :show, :create, :update, :destroy ] do
        member do
          post :activate
          post :deactivate
        end
        collection do
          post :process_triggers
          get :stats
        end
      end
    end

    # File routes
    post "/file/upload", to: "file#upload"
    post "/file/:id/extract", to: "file#extract"
    post "/file/:id/analyze", to: "file#analyze"
    get "/file/:id/status", to: "file#status"
    get "/files/:filename", to: "file#serve"
    get "/file/processor/health", to: "file#processor_health"

    # Subscription routes
    get "/subscriptions", to: "subscriptions#index"
    get "/subscriptions/current", to: "subscriptions#current_subscription"
    post "/subscriptions/create_checkout_session", to: "subscriptions#create_checkout_session"
    post "/subscriptions/update_status", to: "subscriptions#update_status"
    post "/subscriptions/cancel", to: "subscriptions#cancel"
    get "/subscriptions/billing_portal", to: "subscriptions#billing_portal"
    get "/subscriptions/billing_history", to: "subscriptions#billing_history"
    get "/subscriptions/success", to: "subscriptions#success"
    get "/subscriptions/cancel_checkout", to: "subscriptions#cancel_checkout"

    # Webhook routes
    post "/webhooks/stripe", to: "webhooks#stripe"

    # Waitlist routes (public)
    post "/waitlist", to: "waitlist_customers#create"
    get "/waitlist/pricing", to: "waitlist_customers#pricing"
    post "/waitlist/validate_promo_code", to: "waitlist_customers#validate_promo_code"

    # Twilio webhook routes
    post "/twilio_webhooks/sms_response", to: "twilio_webhooks#sms_response"

    # SMS responses routes (admin interface)
    resources :sms_responses, only: [ :index, :show ] do
      collection do
        get :stats
      end
    end

    # iCal feed route (public, token-based)
    get "/ical/:token/tasks.ics", to: "api/v1/ical_feeds#show", as: :ical_feed

    # Rollout integration routes
    get "/rollout/token", to: "rollout#token"
    get "/rollout/credentials", to: "rollout#credentials"
    post "/rollout/credentials", to: "rollout#create_credential"
    patch "/rollout/credentials/:id", to: "rollout#update_credential"
    delete "/rollout/credentials/:id", to: "rollout#destroy_credential"
    get "/rollout/offices", to: "rollout#offices"
    get "/rollout/task_templates", to: "rollout#task_templates"
    get "/rollout/users", to: "rollout#users"
    get "/rollout/sources", to: "rollout#sources"

    # Voice API routes
    get "/voice/status", to: "voice#status"
    post "/voice/test", to: "voice#test"

    # Report routes
    post "/report/problem", to: "reports#problem"
end
