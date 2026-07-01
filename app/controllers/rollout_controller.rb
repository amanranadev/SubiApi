# frozen_string_literal: true

# Controller for Rollout integration
# Generates JWT tokens for Rollout's authentication UI component
class RolloutController < ApplicationController
  before_action :authenticate_user

  # GET /rollout/token
  # Generates a short-lived JWT token for Rollout's frontend components
  def token
    rollout_token = generate_rollout_token(current_user.id.to_s)
    render json: { token: rollout_token }
  end

  # GET /rollout/credentials
  # Returns the user's connected Rollout credentials
  def credentials
    credentials = RolloutCredential.where(user_id: current_user.id)
    render json: {
      credentials: credentials.map do |cred|
        {
          id: cred.id,
          credential_id: cred.credential_id,
          app_key: cred.app_key,
          connected_at: cred.created_at,
          metadata: cred.metadata
        }
      end
    }
  end

  # POST /rollout/credentials
  # Stores a new Rollout credential after user connects an integration
  def create_credential
    credential = RolloutCredential.find_or_initialize_by(
      user_id: current_user.id,
      credential_id: params[:credential_id]
    )
    credential.app_key = params[:app_key]
    credential.save!

    render json: {
      id: credential.id,
      credential_id: credential.credential_id,
      app_key: credential.app_key
    }, status: :created
  rescue ActiveRecord::RecordInvalid => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  # DELETE /rollout/credentials/:id
  # Removes a Rollout credential
  def destroy_credential
    credential = RolloutCredential.find_by(id: params[:id], user_id: current_user.id)

    if credential
      credential.destroy
      head :no_content
    else
      render json: { error: "Credential not found" }, status: :not_found
    end
  end

  # PATCH /rollout/credentials/:id
  # Updates a Rollout credential's metadata (e.g., office_id, compliance_checklist_id for SkySlope)
  def update_credential
    credential = RolloutCredential.find_by(id: params[:id], user_id: current_user.id)

    unless credential
      return render json: { error: "Credential not found" }, status: :not_found
    end

    # Get metadata from params - use permit with specific keys for safety
    metadata_param = params.require(:metadata).permit(
      :office_id, :office_name,
      :compliance_checklist_id, :compliance_checklist_name,
      :participating_user_id, :participating_user_name, :participating_user_email,
      :source_id, :source_name
    ).to_h
    new_metadata = credential.metadata.merge(metadata_param)

    Rails.logger.info "[RolloutController] Updating credential #{credential.id} metadata: #{new_metadata.inspect}"

    if credential.update(metadata: new_metadata)
      render json: {
        id: credential.id,
        credential_id: credential.credential_id,
        app_key: credential.app_key,
        metadata: credential.metadata
      }
    else
      render json: { errors: credential.errors.full_messages }, status: :unprocessable_entity
    end
  end

  # GET /rollout/offices
  # Fetches available offices from the TMS for the user's credential
  def offices
    app_key = params[:app_key] || RolloutCredential::SKYSLOPE
    credential = RolloutCredential.find_by(user_id: current_user.id, app_key: app_key)

    unless credential
      return render json: { error: "No credential found for #{app_key}" }, status: :not_found
    end

    service = Rollout::RolloutTmsService.new(credential)
    offices = service.fetch_offices

    render json: { offices: offices }
  rescue StandardError => e
    Rails.logger.error "[RolloutController] Failed to fetch offices: #{e.message}"
    render json: { error: e.message }, status: :unprocessable_entity
  end

  # GET /rollout/task_templates
  # Fetches available compliance checklists from the TMS for the user's credential
  def task_templates
    app_key = params[:app_key] || RolloutCredential::SKYSLOPE
    credential = RolloutCredential.find_by(user_id: current_user.id, app_key: app_key)

    unless credential
      return render json: { error: "No credential found for #{app_key}" }, status: :not_found
    end

    service = Rollout::RolloutTmsService.new(credential)
    templates = service.fetch_task_templates

    render json: { task_templates: templates }
  rescue StandardError => e
    Rails.logger.error "[RolloutController] Failed to fetch task templates: #{e.message}"
    render json: { error: e.message }, status: :unprocessable_entity
  end

  # GET /rollout/users
  # Fetches available users from the TMS for the user's credential
  # Supports optional email search parameter for large user lists
  def users
    app_key = params[:app_key] || RolloutCredential::SKYSLOPE
    credential = RolloutCredential.find_by(user_id: current_user.id, app_key: app_key)

    unless credential
      return render json: { error: "No credential found for #{app_key}" }, status: :not_found
    end

    service = Rollout::RolloutTmsService.new(credential)
    users_list = service.fetch_users(email: params[:email], limit: params[:limit]&.to_i || 50)

    render json: { users: users_list }
  rescue StandardError => e
    Rails.logger.error "[RolloutController] Failed to fetch users: #{e.message}"
    render json: { error: e.message }, status: :unprocessable_entity
  end

  # GET /rollout/sources
  # Fetches available lead sources from the TMS for the user's credential
  def sources
    app_key = params[:app_key] || RolloutCredential::SKYSLOPE
    credential = RolloutCredential.find_by(user_id: current_user.id, app_key: app_key)

    unless credential
      return render json: { error: "No credential found for #{app_key}" }, status: :not_found
    end

    service = Rollout::RolloutTmsService.new(credential)
    sources_list = service.fetch_sources

    render json: { sources: sources_list }
  rescue StandardError => e
    Rails.logger.error "[RolloutController] Failed to fetch sources: #{e.message}"
    render json: { error: e.message }, status: :unprocessable_entity
  end

  private

  def generate_rollout_token(user_id)
    now = Time.current.to_i

    payload = {
      iss: Rails.application.credentials.dig(:rollout, :client_id),
      sub: user_id,
      iat: now,
      exp: now + 900 # 15 minutes
    }

    JWT.encode(payload, Rails.application.credentials.dig(:rollout, :client_secret), "HS512")
  end
end
