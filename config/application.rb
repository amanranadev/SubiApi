require_relative "boot"

require "rails/all"

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

# Explicitly require Devise and devise-jwt
require "devise"
require "devise/jwt"

module Subi
  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 8.0

    # Please, add to the `ignore` list any other `lib` subdirectories that do
    # not contain `.rb` files, or that should not be reloaded or eager loaded.
    # Common ones are `templates`, `generators`, or `middleware`, for example.
    config.autoload_lib(ignore: %w[assets tasks])

    # Fix for frozen array issue in Rails 8.0.2 with autoload paths
    config.autoload_paths = config.autoload_paths.dup

    # Configuration for the application, engines, and railties goes here.
    #
    # These settings can be overridden in specific environments using the files
    # in config/environments, which are processed later.
    #
    # config.time_zone = "Central Time (US & Canada)"
    # config.eager_load_paths << Rails.root.join("extras")

    # Only loads a smaller set of middleware suitable for API only apps.
    # Middleware like session, flash, cookies can be added back manually.
    # Skip views, helpers and assets when generating a new resource.
    config.api_only = true

    # Configure Active Record encryption for sensitive data
    config.active_record.encryption.primary_key = Rails.application.credentials.active_record_encryption&.primary_key
    config.active_record.encryption.deterministic_key = Rails.application.credentials.active_record_encryption&.deterministic_key
    config.active_record.encryption.key_derivation_salt = Rails.application.credentials.active_record_encryption&.key_derivation_salt

    # Enable session middleware for OmniAuth
    config.middleware.use ActionDispatch::Cookies
    config.middleware.use ActionDispatch::Session::CookieStore, key: "_subi_session"

    # Remove Rack::Protection middleware and rely on Rails' built-in CSRF protection
    # Rails automatically handles CSRF protection for non-API-only apps
    config.middleware.delete Rack::Protection
  end
end
