class UserPhoneNumbersController < ApplicationController
  before_action :authenticate_user
  load_and_authorize_resource :user_phone_number

  # GET /users/:user_id/phone_numbers
  def index
    # @user_phone_numbers is loaded by CanCanCan
    render :index, formats: :json
  end

  # POST /users/:user_id/phone_numbers
  def create
    # @user_phone_number is initialized by CanCanCan
    params_hash = user_phone_number_params

    # Normalize phone number to 10-digit format before saving
    if params_hash[:phone_number].present?
      normalized = normalize_phone_number_for_storage(params_hash[:phone_number])
      if normalized.present?
        params_hash[:phone_number] = normalized
      else
        render json: { errors: [ "Invalid phone number format. Must be 10 digits (e.g., 1234567890)" ] }, status: :unprocessable_entity
        return
      end
    end

    @user_phone_number.assign_attributes(params_hash)

    if @user_phone_number.save
      render :create, formats: :json, status: :created
    else
      @errors = @user_phone_number.errors.full_messages
      render :error, formats: :json, status: :unprocessable_entity
    end
  end

  # GET /user-phone-numbers/:id
  def show
    render :show, formats: :json
  end

  # DELETE /user_phone_numbers/:id
  def destroy
    # CanCanCan will handle authorization
    @user_phone_number.destroy
    head :no_content
  end

  private

  def user_phone_number_params
    # Handle both direct and nested parameters
    permitted_params = if params[:user_phone_number].present?
      params.require(:user_phone_number).permit(:phone_number)
    else
      params.permit(:phone_number)
    end

    permitted_params.merge(user: current_user)
  end

  # Normalize phone number to 10-digit format (xxxxxxxxxx) for storage
  # Removes all formatting, country codes, and + signs
  def normalize_phone_number_for_storage(phone_number)
    return nil unless phone_number.present?

    # Remove all non-digit characters
    cleaned = phone_number.to_s.gsub(/\D/, "")

    # Remove country code if present (US: 1 at the start)
    if cleaned.length == 11 && cleaned.start_with?("1")
      # US number with country code: 1xxxxxxxxxx -> xxxxxxxxxx
      cleaned = cleaned[1..-1]
    elsif cleaned.length > 10
      # If longer than 10, try to extract last 10 digits (handles +1 prefix)
      cleaned = cleaned[-10..-1] if cleaned.length >= 10
    end

    # Validate we have exactly 10 digits
    if cleaned.length == 10 && cleaned.match?(/\A\d{10}\z/)
      cleaned
    else
      Rails.logger.warn "Unable to normalize phone number to 10 digits: #{phone_number.inspect} (cleaned: #{cleaned}, length: #{cleaned.length})"
      nil
    end
  end
end
