class NotificationTriggersController < ApplicationController
  before_action :authenticate_user
  before_action :set_team
  before_action :set_notification_trigger, only: [ :show, :update, :destroy, :activate, :deactivate ]
  load_and_authorize_resource :notification_trigger, through: :team

  # GET /teams/:team_id/notification_triggers
  def index
    @notification_triggers = @team.notification_triggers
      .includes(:team_notification_type)
      .order(:priority, :created_at)

    render :index, formats: :json
  end

  # GET /teams/:team_id/notification_triggers/:id
  def show
    render :show, formats: :json
  end

  # POST /teams/:team_id/notification_triggers
  def create
    validation = NotificationTriggerService.validate_trigger_conditions(
      notification_trigger_params[:trigger_type],
      notification_trigger_params[:trigger_condition] || {}
    )

    unless validation[:valid]
      return render json: { errors: validation[:errors] }, status: :unprocessable_entity
    end

    @notification_trigger = @team.notification_triggers.build(notification_trigger_params)

    if @notification_trigger.save
      render :show, formats: :json, status: :created
    else
      render json: { errors: @notification_trigger.errors.full_messages }, status: :unprocessable_entity
    end
  end

  # PUT /teams/:team_id/notification_triggers/:id
  def update
    if notification_trigger_params[:trigger_condition].present?
      validation = NotificationTriggerService.validate_trigger_conditions(
        @notification_trigger.trigger_type,
        notification_trigger_params[:trigger_condition]
      )

      unless validation[:valid]
        return render json: { errors: validation[:errors] }, status: :unprocessable_entity
      end
    end

    if @notification_trigger.update(notification_trigger_params)
      render :show, formats: :json
    else
      render json: { errors: @notification_trigger.errors.full_messages }, status: :unprocessable_entity
    end
  end

  # DELETE /teams/:team_id/notification_triggers/:id
  def destroy
    @notification_trigger.destroy
    head :no_content
  end

  # POST /teams/:team_id/notification_triggers/:id/activate
  def activate
    NotificationTriggerService.activate_trigger(@notification_trigger)
    render :show, formats: :json
  end

  # POST /teams/:team_id/notification_triggers/:id/deactivate
  def deactivate
    NotificationTriggerService.deactivate_trigger(@notification_trigger)
    render :show, formats: :json
  end

  # POST /teams/:team_id/notification_triggers/process
  def process_triggers
    NotificationTriggerService.process_team_triggers(@team.id)

    render json: {
      message: "Notification triggers processing started for team #{@team.name}",
      team_id: @team.id
    }
  end

  # GET /teams/:team_id/notification_triggers/stats
  def stats
    stats = NotificationTriggerService.get_trigger_stats(@team.id)
    render json: stats
  end

  private

  def set_team
    @team = Team.find(params[:team_id])
    authorize! :read, @team
  end

  def set_notification_trigger
    @notification_trigger = @team.notification_triggers.find(params[:id])
  end

  def notification_trigger_params
    params.require(:notification_trigger).permit(
      :team_notification_type_id,
      :trigger_type,
      :description,
      :priority,
      :is_active,
      trigger_condition: {}
    )
  end
end
