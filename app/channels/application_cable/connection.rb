module ApplicationCable
  class Connection < ActionCable::Connection::Base
    identified_by :current_user

    def connect
      self.current_user = find_verified_user
    rescue => e
      reject_unauthorized_connection
    end

    private

    def find_verified_user
      token = request.params[:token] || extract_token_from_headers

      unless token
        Rails.logger.error "No token provided for WebSocket connection"
        return reject_unauthorized_connection
      end

      begin
        Rails.logger.info "Attempting to decode JWT token for WebSocket connection"
        decoded = JWT.decode(token, jwt_secret, true, algorithm: "HS256")[0]
        jti = decoded["jti"]

        if JwtDenylist.exists?(jti: jti)
          Rails.logger.error "Token is in denylist: #{jti}"
          return reject_unauthorized_connection
        end

        user_id = decoded["sub"]
        Rails.logger.info "Looking up user with ID: #{user_id}"
        user = User.find(user_id)

        unless user
          Rails.logger.error "User not found with ID: #{user_id}"
          return reject_unauthorized_connection
        end

        Rails.logger.info "Successfully authenticated user: #{user.email}"
        user
      rescue JWT::DecodeError => e
        Rails.logger.error "JWT decode error: #{e.message}"
        reject_unauthorized_connection
      rescue JWT::ExpiredSignature => e
        Rails.logger.error "JWT expired: #{e.message}"
        reject_unauthorized_connection
      rescue ActiveRecord::RecordNotFound => e
        Rails.logger.error "User not found: #{e.message}"
        reject_unauthorized_connection
      rescue => e
        Rails.logger.error "Unexpected error in WebSocket authentication: #{e.message}"
        reject_unauthorized_connection
      end
    end

    def extract_token_from_headers
      auth_header = request.headers["Authorization"]
      return nil unless auth_header&.start_with?("Bearer ")
      auth_header.split(" ")[1]
    end

    def jwt_secret
      ENV["JWT_SECRET"] || Rails.application.credentials.secret_key_base
    end
  end
end
