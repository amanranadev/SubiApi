class PasswordChangesController < ApplicationController
  before_action :authenticate_user!

  # POST /auth/change-password
  # Change user password with current password validation
  def create
    current_password = params[:current_password]
    new_password = params[:new_password]
    new_password_confirmation = params[:new_password_confirmation]

    # Validate required parameters
    if current_password.blank? || new_password.blank? || new_password_confirmation.blank?
      return render json: {
        error: "Current password, new password, and confirmation are required"
      }, status: :unprocessable_entity
    end

    # Validate current password
    unless current_user.valid_password?(current_password)
      return render json: {
        error: "Current password is incorrect"
      }, status: :unprocessable_entity
    end

    # Validate new password confirmation
    unless new_password == new_password_confirmation
      return render json: {
        error: "New password and confirmation do not match"
      }, status: :unprocessable_entity
    end

    # Validate new password strength
    strength = calculate_password_strength(new_password)
    if strength[:score] < 3
      return render json: {
        error: "Password is too weak",
        feedback: strength[:feedback]
      }, status: :unprocessable_entity
    end

    # Check if new password is different from current password
    if current_user.valid_password?(new_password)
      return render json: {
        error: "New password must be different from current password"
      }, status: :unprocessable_entity
    end

    # Update password
    if current_user.update(password: new_password, password_confirmation: new_password_confirmation)
      # Log password change for security audit
      Rails.logger.info "Password changed for user #{current_user.id} (#{current_user.email})"

      render json: {
        message: "Password has been changed successfully"
      }, status: :ok
    else
      render json: {
        error: "Failed to update password",
        details: current_user.errors.full_messages
      }, status: :unprocessable_entity
    end
  end

  # GET /auth/password-strength
  # Check password strength without changing it
  def check_strength
    password = params[:password]

    if password.blank?
      return render json: {
        error: "Password is required"
      }, status: :unprocessable_entity
    end

    strength = calculate_password_strength(password)

    render json: {
      strength: strength[:level],
      score: strength[:score],
      feedback: strength[:feedback],
      valid: strength[:score] >= 3
    }, status: :ok
  end

  private

  def calculate_password_strength(password)
    score = 0
    feedback = []

    # Length check
    if password.length >= 8
      score += 1
    else
      feedback << "Use at least 8 characters"
    end

    # Uppercase check
    if password.match?(/[A-Z]/)
      score += 1
    else
      feedback << "Include uppercase letters"
    end

    # Lowercase check
    if password.match?(/[a-z]/)
      score += 1
    else
      feedback << "Include lowercase letters"
    end

    # Number check
    if password.match?(/\d/)
      score += 1
    else
      feedback << "Include numbers"
    end

    # Special character check
    if password.match?(/[!@#$%^&*(),.?":{}|<>]/)
      score += 1
    else
      feedback << "Include special characters"
    end

    # Determine strength level
    level = case score
    when 0..1
             "weak"
    when 2..3
             "medium"
    when 4..5
             "strong"
    else
             "weak"
    end

    {
      level: level,
      score: score,
      feedback: feedback
    }
  end
end
