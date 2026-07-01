class TransactionTasksController < ApplicationController
  authorize_resource
  before_action :load_resource, only: [ :show, :update, :destroy, :complete ]
  before_action :build_resource, only: [ :create ]

  # GET /transaction_tasks
  def index
    tasks = TransactionTask.joins(:parent_transaction)
                           .includes(:parent_transaction)
                           .accessible_by(current_ability)

    # Filter by search term
    if params[:search].present?
      search_term = "%#{params[:search]}%"
      tasks = tasks.where(
        "transaction_tasks.name ILIKE ? OR transaction_tasks.description ILIKE ? OR transaction_tasks.information ILIKE ?",
        search_term, search_term, search_term
      )
    end

    # Filter by status
    if params[:status].present?
      tasks = tasks.where(status: Array(params[:status]))
    end

    # Filter by type
    if params[:type].present?
      tasks = tasks.where(transaction_task_type: Array(params[:type]))
    end

    # Filter by completed
    if params.key?(:completed)
      tasks = tasks.where(completed: ActiveModel::Type::Boolean.new.cast(params[:completed]))
    end

    # Filter by transaction_id
    if params[:transaction_id].present?
      tasks = tasks.where(transaction_id: params[:transaction_id])
    end

    # Sort
    if params[:sort_by].present?
      sort_direction = params[:sort_direction] == "DESC" ? :desc : :asc

      case params[:sort_by]
      when "NAME"
        tasks = tasks.order(name: sort_direction)
      when "INFORMATION"
        tasks = tasks.order(information: sort_direction)
      when "STATUS"
        tasks = tasks.order(status: sort_direction)
      when "DUE_DATE"
        tasks = tasks.order(due_date: sort_direction)
      when "TYPE"
        tasks = tasks.order(transaction_task_type: sort_direction)
      when "COMPLETED"
        tasks = tasks.order(completed: sort_direction)
      end
    else
      tasks = tasks.order(created_at: :desc)
    end

    # Pagination
    limit = [ params[:limit]&.to_i || 25, 100 ].min
    page = params[:page]&.to_i || 1

    @pagy, @transaction_tasks = pagy(tasks, items: limit, page: page, overflow: :last_page)

    render :index, formats: :json
  end

  # GET /transaction_tasks/:id
  def show
    render :show, formats: :json
  end

  # POST /transaction_tasks
  def create
    # Verify that the transaction belongs to the current user
    transaction = current_user.transactions.find(params[:transaction_id])
    @transaction_task.parent_transaction = transaction

    if @transaction_task.save
      render :create, formats: :json, status: :created
    else
      render json: { errors: @transaction_task.errors.full_messages }, status: :unprocessable_entity
    end
  end

  # PUT /transaction_tasks/:id
  def update
    if @transaction_task.update(transaction_task_params)
      render :update, formats: :json
    else
      render json: { errors: @transaction_task.errors.full_messages }, status: :unprocessable_entity
    end
  end

  # DELETE /transaction_tasks/:id
  def destroy
    @transaction_task.destroy
    head :no_content
  end

  # PATCH /transaction_tasks/:id/complete
  def complete
    if @transaction_task.update(completed: true)
      render :complete, formats: :json
    else
      render json: { errors: @transaction_task.errors.full_messages }, status: :unprocessable_entity
    end
  end

  private

  def load_resource
    @transaction_task = TransactionTask.joins(:parent_transaction).accessible_by(current_ability).find(params[:id])
  end

  def build_resource
    @transaction_task = TransactionTask.new(transaction_task_params)
  end

  def transaction_task_params
    params.permit(:due_date, :completed, :transaction_id, :status,
                 :transaction_task_type, :description, :information, :name, :task_id,
                 :priority, :checklist_task_id)
  end
end
