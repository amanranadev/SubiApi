class TeamsController < ApplicationController
  before_action :authenticate_user
  load_and_authorize_resource
  before_action :load_team_for_nested_actions, only: [ :update_member_role, :destroy_member ]

  # GET /teams
  def index
    render :index, formats: :json
  end

  # GET /teams/:id
  def show
    render :show, formats: :json
  end

  # PUT /teams/:id
  def update
    # Update team attributes (excluding logo)
    if @team.update(team_params)
      # Handle logo attachment/removal separately if provided as direct parameter
      if params.key?(:logo)
        if params[:logo].to_s.downcase == "null"
          @team.logo.purge if @team.logo.attached?
        elsif params[:logo].present?
          @team.logo.attach(params[:logo])
        end
      end

      # Handle logo attachment/removal if provided as nested parameter
      if params[:team] && params[:team].key?(:logo)
        if params[:team][:logo].to_s.downcase == "null"
          @team.logo.purge if @team.logo.attached?
        elsif params[:team][:logo].present?
          @team.logo.attach(params[:team][:logo])
        end
      end

      render :show, formats: :json
    else
      render json: { errors: @team.errors.full_messages }, status: :unprocessable_entity
    end
  end

  # PUT /teams/:team_id/members/:user_id/role
  def update_member_role
    # Find the team user
    @team_user = @team.team_users.find_by(user_id: params[:user_id])

    # Return not found if team user doesn't exist
    unless @team_user
      return render json: { error: "Team member not found" }, status: :not_found
    end

    # Update the role
    if @team_user.update(role: params[:role])
      render json: {
        message: "Role updated successfully",
        team_user: {
          id: @team_user.id,
          user_id: @team_user.user_id,
          team_id: @team_user.team_id,
          role: @team_user.role
        }
      }
    else
      render json: { errors: @team_user.errors.full_messages }, status: :unprocessable_entity
    end
  end

  # DELETE /teams/:team_id/members/:user_id
  def destroy_member
    # Find the team user
    @team_user = @team.team_users.find_by(user_id: params[:user_id])

    # Return not found if team user doesn't exist
    unless @team_user
      return render json: { error: "Team member not found" }, status: :not_found
    end

    # Prevent removing the last owner
    if @team_user.owner? && @team.team_users.where(role: :owner).count <= 1
      return render json: { error: "Cannot remove the last owner of the team" }, status: :unprocessable_entity
    end

    # Delete the team user
    if @team_user.destroy
      render json: { message: "Team member removed successfully" }
    else
      render json: { errors: @team_user.errors.full_messages }, status: :unprocessable_entity
    end
  end

  private

  def load_team_for_nested_actions
    @team = Team.find(params[:team_id])
    authorize! :manage, @team
  rescue ActiveRecord::RecordNotFound
    render json: { error: "Team not found" }, status: :not_found
  end

  def team_params
    if params[:team].present?
      params.require(:team).permit(:name, :description, :contact_email)
    else
      params.permit(:name, :description, :contact_email)
    end
  end
end
