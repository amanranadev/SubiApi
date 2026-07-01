source "https://rubygems.org"

# Bundle edge Rails instead: gem "rails", github: "rails/rails", branch: "main"
gem "rails", "~> 8.0.2"
# Use postgresql as the database for Active Record
gem "pg", "~> 1.1"
# Use the Puma web server [https://github.com/puma/puma]
gem "puma", ">= 5.0"
# Build JSON APIs with ease [https://github.com/rails/jbuilder]
# gem "jbuilder"

# Use Active Model has_secure_password [https://guides.rubyonrails.org/active_model_basics.html#securepassword]
# gem "bcrypt", "~> 3.1.7"

# Windows does not include zoneinfo files, so bundle the tzinfo-data gem
gem "tzinfo-data", platforms: %i[ windows jruby ]

# Use the database-backed adapters for Rails.cache, Active Job, and Action Cable
# gem "solid_cache"
# gem "solid_queue" # Replaced with Sidekiq
# gem "solid_cable"

# Reduces boot times through caching; required in config/boot.rb
gem "bootsnap", require: false

# Deploy this application anywhere as a Docker container [https://kamal-deploy.org]
gem "kamal", require: false

# Add HTTP asset caching/compression and X-Sendfile acceleration to Puma [https://github.com/basecamp/thruster/]
gem "thruster", require: false

# Use Active Storage variants [https://guides.rubyonrails.org/active_storage_overview.html#transforming-images]
gem "image_processing", "~> 1.2"

# Use Rack CORS for handling Cross-Origin Resource Sharing (CORS), making cross-origin Ajax possible
# gem "rack-cors"

group :development, :test do
  # See https://guides.rubyonrails.org/debugging_rails_applications.html#debugging-with-the-debug-gem
  gem "debug", platforms: %i[ mri windows mingw x64_mingw ], require: "debug/prelude"
  gem "byebug"
  # Static analysis for security vulnerabilities [https://brakemanscanner.org/]
  gem "brakeman", "~> 8.0", require: false

  # Omakase Ruby styling [https://github.com/rails/rubocop-rails-omakase/]
  gem "rubocop-rails-omakase", require: false
  gem "rspec-rails", "~> 8.0"
  gem "factory_bot_rails", "~> 6.2"
  gem "faker", "~> 3.2"
  gem "database_cleaner-active_record", "~> 2.1"
  gem "simplecov", "~> 0.22.0", require: false
  gem "shoulda-matchers", "~> 5.3"
  gem "webmock", "~> 3.19"
  gem "vcr", "~> 6.2"
end

# CORS support
gem "rack-cors", "~> 3.0"

# Documentation
gem "rswag-api", "~> 2.11"
gem "rswag-ui", "~> 2.11"

group :development, :test do
  gem "rswag-specs", "~> 2.11"
end

# Background processing
gem "sidekiq", "~> 7.2"
gem "sidekiq-cron", "~> 1.12"
gem "google-api-client", "~> 0.53.0"

# AnyCable for WebSocket support
gem "anycable-rails", "~> 1.4"

# Environment variables
gem "dotenv-rails", "~> 2.8"

# Pagination
gem "pagy", "~> 9.3"

# AI/LLM support
gem "ruby_llm", "1.3.2beta1"
gem "ruby-openai", "~> 7.0"
gem "websocket", "~> 1.2"
gem "websocket-client-simple", "~> 0.6"

# File handling
gem "pdf-reader", "~> 2.11"
gem "hexapdf", "~> 0.30"
gem "docx", "~> 0.8"

# API and serialization
gem "jbuilder", "~> 2.11"

# Authentication
gem "devise", "~> 4.9"
gem "devise-jwt", "~> 0.12.1"
gem "omniauth", "~> 2.1"
gem "omniauth-google-oauth2", "~> 1.1"
gem "omniauth-microsoft_graph", "~> 2.0"
# gem 'omniauth-rails_csrf_protection', '~> 1.0'

gem "cancancan", "~> 3.6"

gem "sqlite3", "~> 2.7"
gem "redis", "~> 5.0"

gem "aws-sdk-s3", "~> 1.190"
gem "aws-sdk-textract", "~> 1.0"

gem "httparty", "~> 0.23.1"

gem "microsoft_graph", "~> 0.22.0"

# Apple Calendar support
gem "calendav", "~> 0.4.0"

# iCal feed generation
gem "icalendar", "~> 2.10"

# Stripe integration
gem "stripe", "~> 12.0"

# Noticed for notification triggers
gem "noticed", "~> 2.8"

# Twilio for SMS notifications
gem "twilio-ruby", "~> 7.0"
