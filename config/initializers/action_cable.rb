# Configure Action Cable allowed request origins
Rails.application.config.action_cable.allowed_request_origins = if Rails.env.production?
  # In production, allow requests from the frontend URL
  # This ensures WebSocket connections are only accepted from authorized origins
  [
    ENV["FRONTEND_URL"],
    # Also allow the URL with https:// prefix if not already included
    ENV["FRONTEND_URL"]&.start_with?("http") ? nil : "https://#{ENV["FRONTEND_URL"]}",
    # Allow WebSocket protocol variants
    ENV["FRONTEND_URL"]&.gsub(/^https?/, "wss"),
    ENV["FRONTEND_URL"]&.gsub(/^https?/, "ws")
  ].compact.uniq
else
  # In development/test, be more permissive
  [ /http:\/\/localhost:\d+/, /https:\/\/localhost:\d+/, "http://localhost:3000", "http://localhost:5173" ]
end
