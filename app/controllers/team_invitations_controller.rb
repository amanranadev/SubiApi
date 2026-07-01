class TeamInvitationsController < ApplicationController
  skip_before_action :authenticate_user, only: [ :show ]
  before_action :authenticate_user!, except: [ :show ]
  before_action :set_team_invitation, only: [ :accept, :reject, :resend, :cancel ]

  # GET /team_invitations
  def index
    # Find the team if team_id is provided
    if params[:team_id].present?
      @team = Team.find_by(id: params[:team_id])

      # Return not found if team doesn't exist
      unless @team
        return render json: { error: "Team not found" }, status: :not_found
      end

      # Check if the user has permission to view invitations for this team
      authorize! :read, TeamInvitation.new(team: @team)

      # Get all invitations for the team
      @team_invitations = @team.team_invitations.pending
    else
      # If mine=true, only return invitations sent to current user's email
      if params[:mine] == "true"
        @team_invitations = TeamInvitation.where(email: current_user.email, status: :pending)
      else
        # Get all invitations the user can manage
        @team_invitations = TeamInvitation.accessible_by(current_ability).pending
      end
    end

    render :index, formats: :json
  end

  # POST /team_invitations
  def create
    # Find the team
    @team = if params[:team_id].present?
              Team.find_by(id: params[:team_id])
    else
              current_user.teams.first
    end

    # Return not found if team doesn't exist
    unless @team
      return render json: { error: "Team not found" }, status: :not_found
    end

    # Check if the user has permission to invite to this team
    authorize! :invite, @team

    # Create the invitation
    @team_invitation = @team.team_invitations.new(team_invitation_params)
    @team_invitation.invited_by = current_user

    if @team_invitation.save
      # Send the invitation email
      host = request.base_url
      TeamInvitationMailer.invite(@team_invitation, host).deliver_later(queue: "mailers")

      render :create, formats: :json, status: :created
    else
      render json: { errors: @team_invitation.errors.full_messages }, status: :unprocessable_entity
    end
  end

  # GET /team_invitations/:token
  def show
    @team_invitation = TeamInvitation.find_by_token_for(:invitation, params[:token])

    if @team_invitation.nil?
      render json: { error: "Invitation not found" }, status: :not_found
    else
      # If user is authenticated, check authorization
      if current_user
        begin
          authorize! :read, @team_invitation
        rescue CanCan::AccessDenied
          # Don't reveal that the invitation exists to unauthorized users
          return render json: { error: "Invitation not found" }, status: :not_found
        end
      end

      render :show, formats: :json
    end
  end

  # POST /team_invitations/:id/accept
  def accept
    # Check authorization
    begin
      authorize! :accept, @team_invitation
    rescue CanCan::AccessDenied
      return render json: { error: "You are not authorized to accept this invitation" }, status: :forbidden
    end

    # Verify the invitation is for the current user's email
    unless current_user.email.downcase == @team_invitation.email.downcase
      return render json: { error: "This invitation was not sent to your email address" }, status: :forbidden
    end

    # Check if the invitation is still pending
    if @team_invitation.pending?
      # Accept the invitation
      @team_invitation.accept(current_user)
      render :accept, formats: :json
    else
      render json: { error: "Invitation has already been #{@team_invitation.status}" }, status: :unprocessable_entity
    end
  end

  # POST /team_invitations/:id/reject
  def reject
    # Check authorization
    begin
      authorize! :reject, @team_invitation
    rescue CanCan::AccessDenied
      return render json: { error: "You are not authorized to reject this invitation" }, status: :forbidden
    end

    # Verify the invitation is for the current user's email
    unless current_user.email.downcase == @team_invitation.email.downcase
      return render json: { error: "This invitation was not sent to your email address" }, status: :forbidden
    end

    # Check if the invitation is still pending
    if @team_invitation.pending?
      # Reject the invitation
      @team_invitation.reject
      render :reject, formats: :json
    else
      render json: { error: "Invitation has already been #{@team_invitation.status}" }, status: :unprocessable_entity
    end
  end

  # POST /team_invitations/:token/resend
  def resend
    # Check authorization
    begin
      authorize! :manage, @team_invitation
    rescue CanCan::AccessDenied
      return render json: { error: "You are not authorized to resend this invitation" }, status: :forbidden
    end

    # Check if the invitation is still pending
    if @team_invitation.pending?
      # Resend the invitation email
      host = request.base_url
      TeamInvitationMailer.invite(@team_invitation, host).deliver_later(queue: "mailers")

      render json: {
        message: "Invitation resent successfully",
        team_invitation: {
          id: @team_invitation.id,
          email: @team_invitation.email,
          role: @team_invitation.role,
          status: @team_invitation.status,
          created_at: @team_invitation.created_at,
          updated_at: @team_invitation.updated_at
        }
      }
    else
      render json: { error: "Cannot resend invitation that has been #{@team_invitation.status}" }, status: :unprocessable_entity
    end
  end

  # DELETE /team_invitations/:token/cancel
  def cancel
    # Check authorization
    begin
      authorize! :manage, @team_invitation
    rescue CanCan::AccessDenied
      return render json: { error: "You are not authorized to cancel this invitation" }, status: :forbidden
    end

    # Check if the invitation is still pending
    if @team_invitation.pending?
      # Cancel the invitation by destroying it
      if @team_invitation.destroy
        render json: { message: "Invitation canceled successfully" }
      else
        render json: { errors: @team_invitation.errors.full_messages }, status: :unprocessable_entity
      end
    else
      render json: { error: "Cannot cancel invitation that has been #{@team_invitation.status}" }, status: :unprocessable_entity
    end
  end

  # PUT /team_invitations/:id
  def update
    # Find the invitation by ID
    @team_invitation = TeamInvitation.find_by(id: params[:id])

    # Return not found if invitation doesn't exist
    unless @team_invitation
      return render json: { error: "Invitation not found" }, status: :not_found
    end

    # Check authorization
    begin
      authorize! :manage, @team_invitation
    rescue CanCan::AccessDenied
      return render json: { error: "You are not authorized to update this invitation" }, status: :forbidden
    end

    # Check if the invitation is still pending
    unless @team_invitation.pending?
      return render json: { error: "Cannot update invitation that has been #{@team_invitation.status}" }, status: :unprocessable_entity
    end

    # Update the invitation role
    if @team_invitation.update(team_invitation_update_params)
      render json: {
        message: "Invitation updated successfully",
        team_invitation: {
          id: @team_invitation.id,
          email: @team_invitation.email,
          role: @team_invitation.role,
          status: @team_invitation.status,
          created_at: @team_invitation.created_at,
          updated_at: @team_invitation.updated_at
        }
      }
    else
      render json: { errors: @team_invitation.errors.full_messages }, status: :unprocessable_entity
    end
  end

  private

  def set_team_invitation
    # For the cancel, resend, and update actions, look up by ID instead of token
    if [ "cancel", "resend", "update" ].include?(action_name)
      @team_invitation = TeamInvitation.find_by(id: params[:id])
    else
      # Use find_by_token_for to find by secure token
      # Try params[:token] first, then params[:id] for backward compatibility
      token = params[:token] || params[:id]
      @team_invitation = TeamInvitation.find_by_token_for(:invitation, token)
    end

    # Return not found if invitation doesn't exist or token has expired
    if @team_invitation.nil?
      render json: { error: "Invitation not found or has expired" }, status: :not_found
    end
  end

  def team_invitation_params
    # Explicitly permit only the required parameters
    params.permit(:email, :role)
  end

  def team_invitation_update_params
    # For updates, only allow changing the role
    params.permit(:role)
  end
end
