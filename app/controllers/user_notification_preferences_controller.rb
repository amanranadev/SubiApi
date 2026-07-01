class UserNotificationPreferencesController < ApplicationController
  before_action :authenticate_user!
  before_action :set_user_notification_preference, only: [ :show, :update, :destroy ]

  # GET /user_notification_preferences
  def index
    @preferences = current_user.user_notification_preference_v2s.includes(:user)
    render :index, formats: :json
  end

  # GET /user_notification_preferences/:id
  def show
    render :show, formats: :json
  end

  # POST /user_notification_preferences
  def create
    @preference = current_user.user_notification_preference_v2s.build(user_notification_preference_params)

    if @preference.save
      render :show, formats: :json, status: :created
    else
      render json: { errors: @preference.errors.full_messages }, status: :unprocessable_entity
    end
  end

  # PUT/PATCH /user_notification_preferences/:id
  def update
    if @preference.update(user_notification_preference_params)
      render :show, formats: :json
    else
      render json: { errors: @preference.errors.full_messages }, status: :unprocessable_entity
    end
  end

  # DELETE /user_notification_preferences/:id
  def destroy
    @preference.destroy
    head :no_content
  end

  # POST /user_notification_preferences/initialize_defaults
  def initialize_defaults
    # Check if user already has preferences
    if current_user.user_notification_preference_v2s.exists?
      return render json: {
        message: "User already has notification preferences configured"
      }, status: :conflict
    end

    begin
      preferences = UserNotificationPreferenceV2.default_preferences_for_user(current_user)
      render json: {
        message: "Default notification preferences created successfully",
        preferences: preferences.map { |pref| serialize_preference(pref) }
      }, status: :created
    rescue => e
      Rails.logger.error "Error creating default preferences: #{e.message}"
      render json: {
        error: "Failed to create default preferences",
        details: e.message
      }, status: :internal_server_error
    end
  end

  # PUT /user_notification_preferences/bulk_update
  def bulk_update
    begin
      updated_preferences = []

      params[:preferences].each do |pref_data|
        preference = current_user.user_notification_preference_v2s.find_by(
          notification_type: pref_data[:notification_type]
        )

        if preference
          preference.update!(
            email_enabled: pref_data[:email_enabled],
            sms_enabled: pref_data[:sms_enabled],
            in_app_enabled: pref_data[:in_app_enabled],
            push_enabled: pref_data[:push_enabled],
            frequency: pref_data[:frequency]
          )
          updated_preferences << preference
        end
      end

      render json: {
        message: "Preferences updated successfully",
        preferences: updated_preferences.map { |pref| serialize_preference(pref) }
      }, status: :ok
    rescue => e
      Rails.logger.error "Error updating preferences: #{e.message}"
      render json: {
        error: "Failed to update preferences",
        details: e.message
      }, status: :unprocessable_entity
    end
  end

  private

  def set_user_notification_preference
    @preference = current_user.user_notification_preference_v2s.find(params[:id])
  rescue ActiveRecord::RecordNotFound
    render json: { error: "Notification preference not found" }, status: :not_found
  end

  def user_notification_preference_params
    params.require(:user_notification_preference).permit(
      :notification_type,
      :title,
      :description,
      :email_enabled,
      :sms_enabled,
      :in_app_enabled,
      :push_enabled,
      :frequency
    )
  end

  def serialize_preference(preference)
    {
      id: preference.id,
      notification_type: preference.notification_type,
      title: preference.title,
      description: preference.description,
      email_enabled: preference.email_enabled,
      sms_enabled: preference.sms_enabled,
      in_app_enabled: preference.in_app_enabled,
      push_enabled: preference.push_enabled,
      frequency: preference.frequency,
      frequency_display: preference.frequency_display,
      frequency_description: preference.frequency_description,
      enabled_methods: preference.enabled_methods,
      created_at: preference.created_at,
      updated_at: preference.updated_at
    }
  end
end
