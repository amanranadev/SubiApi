class OnboardingProfilesController < ApplicationController
  before_action :authenticate_user!

  # POST /onboarding_profiles
  def create
    # Handle both agent and transaction coordinator profile creation
    results = {}
    errors = []

    # Create agent profile if user is agent or both
    if current_user.agent? || current_user.both?
      if current_user.agent.present?
        errors << "User already has an agent profile"
      else
        agent = current_user.build_agent(agent_params)
        if agent.save
          results[:agent] = AgentSerializer.new(agent).as_json
        else
          errors << { agent: agent.errors.full_messages }
        end
      end
    end

    # Create transaction coordinator profile if user is transaction_coordinator or both
    if current_user.transaction_coordinator? || current_user.both?
      if current_user.transaction_coordinator.present?
        errors << "User already has a transaction coordinator profile"
      else
        tc = current_user.build_transaction_coordinator(transaction_coordinator_params)
        if tc.save
          results[:transaction_coordinator] = TransactionCoordinatorSerializer.new(tc).as_json
        else
          errors << { transaction_coordinator: tc.errors.full_messages }
        end
      end
    end

    if errors.empty?
      render json: {
        message: "Profile(s) created successfully",
        data: results
      }, status: :created
    else
      render json: {
        message: "Some profiles could not be created",
        errors: errors,
        data: results
      }, status: :unprocessable_entity
    end
  end

  # PUT /onboarding_profiles
  def update
    # Handle updating both agent and transaction coordinator profiles
    results = {}
    errors = []

    # Update agent profile if it exists and params are provided
    if current_user.agent.present? && agent_params.present?
      if current_user.agent.update(agent_params)
        results[:agent] = AgentSerializer.new(current_user.agent).as_json
      else
        errors << { agent: current_user.agent.errors.full_messages }
      end
    end

    # Update transaction coordinator profile if it exists and params are provided
    if current_user.transaction_coordinator.present? && transaction_coordinator_params.present?
      if current_user.transaction_coordinator.update(transaction_coordinator_params)
        results[:transaction_coordinator] = TransactionCoordinatorSerializer.new(current_user.transaction_coordinator).as_json
      else
        errors << { transaction_coordinator: current_user.transaction_coordinator.errors.full_messages }
      end
    end

    if errors.empty?
      render json: {
        message: "Profile(s) updated successfully",
        data: results
      }
    else
      render json: {
        message: "Some profiles could not be updated",
        errors: errors,
        data: results
      }, status: :unprocessable_entity
    end
  end

  # GET /onboarding_profiles
  def show
    # Return both profiles if they exist
    data = {}
    data[:agent] = AgentSerializer.new(current_user.agent).as_json if current_user.agent.present?
    data[:transaction_coordinator] = TransactionCoordinatorSerializer.new(current_user.transaction_coordinator).as_json if current_user.transaction_coordinator.present?

    render json: {
      data: data,
      user_type: current_user.user_type
    }
  end

  private

  def agent_params
    return {} unless params[:agent].present?

    params.require(:agent).permit(
      :agent_name,
      :brokerage_name,
      :name_of_team,
      :managing_broker_name,
      :managing_broker_phone,
      :phone,
      :email,
      :website,
      :license,
      :socials,
      :avatar
    )
  end

  def transaction_coordinator_params
    return {} unless params[:transaction_coordinator].present?

    params.require(:transaction_coordinator).permit(
      :company_name,
      :name_of_individual,
      :what_counties_serve,
      :phone,
      :email,
      :website,
      :license,
      :socials,
      :avatar
    )
  end
end
