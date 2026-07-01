# JWT Configuration
#
# This initializer sets up JWT configuration for the application.
# It allows using either Rails credentials or environment variables for the JWT secret.

module JWT
  module Secret
    def self.key
      # Use JWT_SECRET environment variable if available, otherwise fall back to Rails credentials
      ENV["JWT_SECRET"] || Rails.application.credentials.secret_key_base
    end
  end
end
