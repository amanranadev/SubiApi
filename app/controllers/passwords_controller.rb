class PasswordsController < ApplicationController
  skip_before_action :authenticate_user, only: [ :create, :validate_token, :reset ]

  # POST /auth/password
  # Request a password reset email
  def create
    user = User.find_by(email: params[:email])

    if user
      # Generate reset password token and send instructions
      raw_token, hashed_token = Devise.token_generator.generate(User, :reset_password_token)

      user.reset_password_token = hashed_token
      user.reset_password_sent_at = Time.now.utc
      user.save(validate: false)

      # Send the password reset email
      Devise::Mailer.reset_password_instructions(user, raw_token).deliver_now
      render json: { message: "Password reset instructions sent to your email" }, status: :ok
    else
      # For security reasons, we still return a success message even if the email doesn't exist
      render json: { message: "Password reset instructions sent to your email" }, status: :ok
    end
  end

  # GET /auth/password/validate
  # Validate a password reset token
  def validate_token
    user = User.find_by(reset_password_token: Devise.token_generator.digest(User, :reset_password_token, params[:token]))

    if user && user.reset_password_period_valid?
      render json: { valid: true }, status: :ok
    else
      render json: { valid: false }, status: :unprocessable_entity
    end
  end

  # PUT /auth/password
  # Reset password with token
  def reset
    user = User.find_by(reset_password_token: Devise.token_generator.digest(User, :reset_password_token, params[:token]))

    if user && user.reset_password_period_valid?
      if params[:password].present? && params[:password] == params[:password_confirmation]
        user.reset_password(params[:password], params[:password_confirmation])
        render json: { message: "Password has been reset successfully" }, status: :ok
      else
        render json: { error: "Passwords do not match or are empty" }, status: :unprocessable_entity
      end
    else
      render json: { error: "Invalid or expired token" }, status: :unprocessable_entity
    end
  end
end
