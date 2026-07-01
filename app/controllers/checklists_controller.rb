class ChecklistsController < ApplicationController
  before_action :authenticate_user!
  before_action :set_checklist, only: [ :show, :update, :destroy, :duplicate ]
  authorize_resource

  def index
    @checklists = Checklist.accessible_by_user(current_user)
                           .includes(:checklist_tasks)

    if params[:search].present?
      search_term = "%#{params[:search].downcase}%"
      @checklists = @checklists.where("LOWER(name) LIKE ? OR LOWER(description) LIKE ?", search_term, search_term)
    end

    @checklists = @checklists.order(created_at: :desc)
    render "index", formats: :json
  end

  def show
    render "show", formats: :json
  end

  def create
    @checklist = Checklist.new(checklist_params)
    @checklist.user = current_user unless params[:checklist][:is_global] && current_user.is_superadmin?

    if @checklist.save
      render "show", formats: :json, status: :created
    else
      render json: { errors: @checklist.errors.full_messages }, status: :unprocessable_entity
    end
  end

  def update
    if @checklist.update(checklist_params)
      render "show", formats: :json
    else
      render json: { errors: @checklist.errors.full_messages }, status: :unprocessable_entity
    end
  end

  def destroy
    @checklist.destroy
    head :no_content
  end

  def duplicate
    @new_checklist = @checklist.dup
    @new_checklist.name = "#{@checklist.name} (Copy)"
    @new_checklist.user = current_user
    @new_checklist.is_global = false

    if @new_checklist.save
      @checklist.checklist_tasks.each do |task|
        new_task = task.dup
        new_task.checklist = @new_checklist
        new_task.save
      end

      @checklist = @new_checklist
      render "show", formats: :json, status: :created
    else
      render json: { errors: @new_checklist.errors.full_messages }, status: :unprocessable_entity
    end
  end

  private

  def set_checklist
    @checklist = Checklist.find(params[:id])
  end

  def checklist_params
    params.require(:checklist).permit(
      :name,
      :description,
      :is_global,
      :team_id,
      checklist_tasks_attributes: [ :id, :name, :days_offset, :priority, :position, :_destroy ]
    )
  end
end
