class ApplicationController < ActionController::API
  include ActionController::Helpers
  include ActionController::Cookies
  include Pagy::Backend

  # Use Devise's authentication
  include Devise::Controllers::Helpers

  before_action :set_default_response_format
  before_action :authenticate_user

  respond_to :json

  rescue_from CanCan::AccessDenied do |exception|
    render json: { error: exception.message }, status: :forbidden
  end

  rescue_from ActiveModel::UnknownAttributeError do |exception|
    Rails.logger.error "UnknownAttributeError: #{exception.message}"
    render json: { error: "Invalid parameter: #{exception.message}" }, status: :unprocessable_entity
  end

  rescue_from ActiveRecord::StatementInvalid do |exception|
    Rails.logger.error "StatementInvalid: #{exception.message}"
    render json: { error: "Database error - a required migration may not have been applied" }, status: :internal_server_error
  end

  private

  def set_default_response_format
    request.format = :json unless params[:format]
  end

  def authenticate_user
    # Skip authentication for OAuth routes (handled by OmniAuth)
    return if request.path.start_with?("/api/auth/google_oauth2") || request.path.start_with?("/api/auth/microsoft_graph")

    # Try to get token from Authorization header
    header = request.headers["Authorization"]
    if header
      token = header.split(" ").last

      begin
        # Decode the token to check if it's in the denylist
        decoded = JWT.decode(token, JWT::Secret.key)[0]
        jti = decoded["jti"]

        # Check if the token is in the denylist
        if jti && JwtDenylist.exists?(jti: jti)
          render json: { error: "Unauthorized - Token has been revoked" }, status: :unauthorized
          return
        end

        # Try to authenticate with the token
        user = User.from_token(token)
        if user
          sign_in(user)
        else
          render json: { error: "Unauthorized - Invalid token" }, status: :unauthorized
        end
      rescue JWT::DecodeError => e
        render json: { error: "Unauthorized - #{e.message}" }, status: :unauthorized
      end
    elsif !user_signed_in?
      # If no valid token and not signed in through Devise session
      render json: { error: "Unauthorized - No token provided" }, status: :unauthorized
    end
  end

  def render_error(message, status = :unprocessable_entity)
    render json: { error: message }, status: status
  end
end
