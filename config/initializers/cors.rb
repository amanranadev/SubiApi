# Be sure to restart your server when you modify this file.

# Avoid CORS issues when API is called from the frontend app.
# Handle Cross-Origin Resource Sharing (CORS) in order to accept cross-origin Ajax requests.

# Read more: https://github.com/cyu/rack-cors

Rails.application.config.middleware.insert_before 0, Rack::Cors do
  allow do
    # When credentials: true is set, origins cannot be '*'
    # Use environment variable to specify allowed origins
    # For development, you can use localhost with different ports
    # Also allow requests from FRONTEND_URL
    origins ENV["CORS_ALLOWED_ORIGINS"]&.split(",") || [ ENV["FRONTEND_URL"], "http://localhost:3000", "http://localhost:5173" ].compact

    resource "*",
      headers: :any,
      methods: [ :get, :post, :put, :patch, :delete, :options, :head ],
      credentials: true
  end
end
