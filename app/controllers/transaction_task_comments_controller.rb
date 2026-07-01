class TransactionTaskCommentsController < ApplicationController
  authorize_resource

  before_action :set_transaction_task
  before_action :set_comment, only: [ :show, :update, :destroy ]

  # GET /transaction_tasks/:transaction_task_id/comments
  def index
    @comments = @transaction_task.transaction_task_comments.order(created_at: :asc)
    render :index, formats: :json
  end

  # GET /transaction_tasks/:transaction_task_id/comments/:id
  def show
    render :show, formats: :json
  end

  # POST /transaction_tasks/:transaction_task_id/comments
  def create
    @comment = @transaction_task.transaction_task_comments.new(comment_params)
    @comment.user = current_user

    if @comment.save
      render :create, formats: :json, status: :created
    else
      render json: { errors: @comment.errors.full_messages }, status: :unprocessable_entity
    end
  end

  # PUT /transaction_tasks/:transaction_task_id/comments/:id
  def update
    if @comment.user_id != current_user.id && !current_user.is_superadmin?
      return render json: { errors: [ "Not authorized to edit this comment" ] }, status: :forbidden
    end

    if @comment.update(comment_params)
      render :update, formats: :json
    else
      render json: { errors: @comment.errors.full_messages }, status: :unprocessable_entity
    end
  end

  # DELETE /transaction_tasks/:transaction_task_id/comments/:id
  def destroy
    if @comment.user_id != current_user.id && !current_user.is_superadmin?
      return render json: { errors: [ "Not authorized to delete this comment" ] }, status: :forbidden
    end

    @comment.destroy
    head :no_content
  end

  private

  def set_transaction_task
    @transaction_task = TransactionTask
      .joins(:parent_transaction)
      .accessible_by(current_ability)
      .find(params[:transaction_task_id])
  end

  def set_comment
    @comment = @transaction_task.transaction_task_comments.find(params[:id])
  end

  def comment_params
    params.require(:transaction_task_comment).permit(:content)
  end
end
