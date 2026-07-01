class UsersController < ApplicationController
  before_action :authenticate_user!
  load_and_authorize_resource except: [ :create, :admin_dashboard ]

  # GET /users
  def index
    render "index", formats: :json
  end

  # GET /users/:id
  def show
    render "show", formats: :json
  end

  # POST /users
  def create
    authorize! :create, User

    # Handle camelCase parameters from frontend
    if params[:firstName].present?
      params[:name] = params[:firstName]
    end

    if params[:first_name].present?
      params[:name] = params[:first_name]
    end

    if params[:lastName].present?
      params[:last_name] = params[:lastName]
    end

    if params[:onboardingCompleted].present?
      params[:onboarding_completed] = params[:onboardingCompleted]
    end

    if params[:startedOnboarding].present?
      params[:started_onboarding] = params[:startedOnboarding]
    end

    if params[:userType].present?
      params[:user_type] = params[:userType]
    end

    # Set password_confirmation if password is provided but password_confirmation is not
    if params[:password].present? && params[:password_confirmation].blank?
      params[:password_confirmation] = params[:password]
    end
    if params[:user] && params[:user][:password].present? && params[:user][:password_confirmation].blank?
      params[:user][:password_confirmation] = params[:user][:password]
    end

    @user = User.new(user_params)
    @user.subscription_plan = SubscriptionPlan.free


    if @user.save
      @user.teams << Team.create
      render "create", status: :created
    else
      render json: { errors: @user.errors.full_messages }, status: :unprocessable_entity
    end
  end

  # PUT /users/:id
  def update
    # Handle camelCase parameters from frontend
    if params[:firstName].present?
      params[:name] = params[:firstName]
      params[:user] = {} if params[:user].nil?
      params[:user][:name] ||= params[:name]
    end

    # Handle first_name parameter
    if params[:first_name].present?
      params[:name] = params[:first_name]
      params[:user] = {} if params[:user].nil?
      params[:user][:name] ||= params[:name]
    end

    # Handle nested firstName parameter
    if params[:user] && params[:user][:firstName].present?
      params[:user][:name] = params[:user][:firstName]
    end

    # Handle nested first_name parameter
    if params[:user] && params[:user][:first_name].present?
      params[:user][:name] = params[:user][:first_name]
    end

    if params[:lastName].present?
      params[:last_name] = params[:lastName]
      params[:user] = {} if params[:user].nil?
      params[:user][:last_name] ||= params[:last_name]
    end

    # Handle nested lastName parameter
    if params[:user] && params[:user][:lastName].present?
      params[:user][:last_name] = params[:user][:lastName]
    end

    if params[:onboardingCompleted].present?
      params[:onboarding_completed] = params[:onboardingCompleted]
    end

    if params[:startedOnboarding].present?
      params[:started_onboarding] = params[:startedOnboarding]
    end

    # Handle managing broker name variations
    if params[:managing_broker_first_name].present? || params[:managing_broker_last_name].present?
      first_name = params[:managing_broker_first_name] || ""
      last_name = params[:managing_broker_last_name] || ""
      params[:managing_broker] = "#{first_name} #{last_name}".strip
    end

    # If we have both direct parameters and nested parameters, merge them
    if params[:user].present? && (params[:onboarding_completed].present? || params[:onboardingCompleted].present? || params[:avatar].present? ||
                                  params[:license_number].present? || params[:brokerage_name].present? || params[:managing_broker].present? ||
                                  params[:managing_broker_first_name].present? || params[:managing_broker_last_name].present? ||
                                  params[:phone_number].present? || params[:website].present? || params[:user][:picture].present?)
      # Extract phone_number separately (will be handled via user_phone_numbers)
      phone_number = params[:phone_number] || params[:user]&.dig(:phone_number)

      # Create a new hash with the nested parameters (excluding picture and phone_number to prevent database corruption)
      user_attributes = params[:user].permit(:email, :password, :name, :last_name, :nickname, :user_type,
                                            :onboarding_completed, :started_onboarding,
                                            :license_number, :brokerage_name, :managing_broker, :website, :picture).to_h

      # Remove picture from user_attributes to prevent database corruption
      user_attributes.delete(:picture)
      user_attributes.delete(:phone_number) # Remove phone_number as it's handled separately

      # Add direct parameters to the hash
      user_attributes[:onboarding_completed] = params[:onboarding_completed] || params[:onboardingCompleted] if params[:onboarding_completed].present? || params[:onboardingCompleted].present?
      user_attributes[:user_type] = params[:user_type] if params[:user_type].present?
      user_attributes[:license_number] = params[:license_number] if params[:license_number].present?
      user_attributes[:brokerage_name] = params[:brokerage_name] if params[:brokerage_name].present?
      user_attributes[:managing_broker] = params[:managing_broker] if params[:managing_broker].present?
      user_attributes[:website] = params[:website] if params[:website].present?

      # Update with the merged parameters
      if @user.update(user_attributes)
        # Handle phone number separately - create or update user_phone_numbers record
        handle_phone_number_update(phone_number) if phone_number.present?
        # Handle avatar attachment separately if provided as direct parameter
        if params[:avatar].present?
          @user.avatar.attach(params[:avatar])
        end

        # Handle avatar attachment if provided as nested parameter
        if params[:user] && params[:user][:avatar].present?
          @user.avatar.attach(params[:user][:avatar])
        end

        # Handle avatar attachment if provided as 'picture' parameter (frontend compatibility)
        if params[:user] && params[:user][:picture].present?
          @user.avatar.attach(params[:user][:picture])
        end

        if params[:first_team_name].present?
          @user.teams.first.update(name: params[:first_team_name])
        elsif @user.teams.first.name.blank?
          @user.teams.first.update(name: @user.name || @user.email.split("@").first)
        end

        render "update"
      else
        render json: { errors: @user.errors.full_messages }, status: :unprocessable_entity
      end
    else
      # Extract phone_number separately (will be handled via user_phone_numbers)
      phone_number = params[:phone_number] || params[:user]&.dig(:phone_number)

      # Use the standard user_params method
      if @user.update(user_params)
        # Handle phone number separately - create or update user_phone_numbers record
        handle_phone_number_update(phone_number) if phone_number.present?

        # Handle avatar attachment if provided
        if params[:avatar].present?
          @user.avatar.attach(params[:avatar])
        end

        # Handle avatar attachment if provided as nested parameter
        if params[:user] && params[:user][:avatar].present?
          @user.avatar.attach(params[:user][:avatar])
        end

        # Handle avatar attachment if provided as 'picture' parameter (frontend compatibility)
        if params[:user] && params[:user][:picture].present?
          @user.avatar.attach(params[:user][:picture])
        end

        # Handle first_team_name update regardless of parameter structure
        if params[:first_team_name].present?
          @user.teams.first.update(name: params[:first_team_name])
        elsif @user.teams.first&.name.blank?
          @user.teams.first.update(name: @user.name || @user.email.split("@").first)
        end

        render "update"
      else
        render json: { errors: @user.errors.full_messages }, status: :unprocessable_entity
      end
    end
  end

  # DELETE /users/:id
  def destroy
    @user.destroy
    head :no_content
  end

  # PATCH /users/:id/onboarding
  def update_onboarding
    # @user is loaded by CanCanCan

    # Handle camelCase parameters from frontend
    if params[:onboardingCompleted].present?
      params[:onboarding_completed] = params[:onboardingCompleted]
    end

    if params[:startedOnboarding].present?
      params[:started_onboarding] = params[:startedOnboarding]
    end

    if @user.update(onboarding_params)
      render "update_onboarding"
    else
      render json: { errors: @user.errors.full_messages }, status: :unprocessable_entity
    end
  end

  # GET /users/:id/ical_url
  def ical_url
    @user.ensure_ical_token
    @user.save! if @user.ical_token_changed?

    url = ical_feed_url(token: @user.ical_token, host: request.base_url)
    render json: { ical_url: url }
  end

  # POST /users/:id/regenerate_ical_token
  def regenerate_ical_token
    @user.regenerate_ical_token!
    url = ical_feed_url(token: @user.ical_token, host: request.base_url)
    render json: { ical_url: url, message: "iCal token regenerated successfully" }
  end

  # GET /admin/users
  # Admin dashboard endpoint - returns users organized by teams
  def admin_dashboard
    authorize! :index, User

    # Build filtered users query with eager loading
    users_query = build_filtered_users_query.includes(:teams, :team_users)

    # Apply pagination
    limit = [ params[:limit]&.to_i || 50, 100 ].min
    page = params[:page]&.to_i || 1
    @pagy, @users = pagy(users_query, items: limit, page: page, overflow: :last_page)

    # Build teams query based on filtered users
    @teams = build_filtered_teams_query

    render "admin_index", formats: :json
  end

  private


  def user_params
    # Handle both direct parameters and nested parameters under :user
    # Note: phone_number is excluded as it's handled separately via user_phone_numbers
    if params[:user].present?
      # If we have nested parameters, use those
      # Only permit snake_case versions of the parameters
      permitted_params = params.require(:user).permit(:email, :password, :password_confirmation, :name, :first_name, :last_name, :nickname,
                                                      :onboarding_completed, :started_onboarding, :user_type,
                                                      :license_number, :brokerage_name, :managing_broker, :website, :picture)
      # Remove picture to prevent database corruption
      permitted_params.except(:picture)
    else
      # If we have direct parameters, use those
      # Only permit snake_case versions of the parameters
      params.permit(:email, :password, :password_confirmation, :name, :first_name, :last_name, :nickname,
                   :onboarding_completed, :started_onboarding, :user_type,
                   :license_number, :brokerage_name, :managing_broker, :website)
    end
  end

  def handle_phone_number_update(phone_number)
    return unless phone_number.present?

    # Normalize phone number to 10-digit format (xxxxxxxxxx)
    normalized_phone = normalize_phone_number_for_storage(phone_number)

    unless normalized_phone.present?
      Rails.logger.error "Unable to normalize phone number for storage: #{phone_number.inspect}"
      return
    end

    # Find or create the first user_phone_number record
    # If user already has a phone number, update it; otherwise create a new one
    existing_phone = @user.user_phone_numbers.first

    if existing_phone
      existing_phone.update(phone_number: normalized_phone)
    else
      @user.user_phone_numbers.create(phone_number: normalized_phone)
    end
  rescue => e
    Rails.logger.error "Error updating user phone number: #{e.message}"
    # Don't fail the entire update if phone number update fails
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

  def onboarding_params
    # Only permit snake_case versions of the parameters
    params.permit(:onboarding_completed, :started_onboarding)
  end

  def build_filtered_users_query
    query = User.all

    # Apply search filter
    if params[:search].present?
      search_term = "%#{params[:search]}%"
      query = query.where(
        "users.email ILIKE ? OR users.name ILIKE ? OR users.last_name ILIKE ? OR users.nickname ILIKE ?",
        search_term, search_term, search_term, search_term
      )
    end

    # Filter by admin status
    if params.key?(:is_superadmin)
      is_admin = ActiveModel::Type::Boolean.new.cast(params[:is_superadmin])
      query = query.where(is_superadmin: is_admin)
    end

    # Filter by users without teams
    if params.key?(:without_team) && ActiveModel::Type::Boolean.new.cast(params[:without_team])
      query = query.left_joins(:team_users).where(team_users: { id: nil }).distinct
    end

    # Apply sorting
    if params[:sort_by].present?
      sort_column = params[:sort_by]
      sort_direction = params[:sort_direction]&.upcase == "ASC" ? :asc : :desc

      allowed_sort_columns = { "email" => :email, "name" => :name, "created_at" => :created_at }
      sort_column = allowed_sort_columns[sort_column] || :created_at

      query = query.order(sort_column => sort_direction)
    else
      query = query.order(created_at: :desc)
    end

    query
  end

  def build_filtered_teams_query
    # If filtering by users without teams, return empty relation
    if params.key?(:without_team) && ActiveModel::Type::Boolean.new.cast(params[:without_team])
      return Team.none
    end

    # If any filter is applied, only show teams of filtered users
    has_filters = params[:search].present? || params.key?(:is_superadmin)

    if has_filters
      user_ids = @users.pluck(:id)
      Team.includes(:users, :team_users)
          .joins(:users)
          .where(users: { id: user_ids })
          .distinct
          .order(:name)
    else
      Team.includes(:users, :team_users).order(:name)
    end
  end
end
