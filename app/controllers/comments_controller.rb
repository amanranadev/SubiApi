class CommentsController < ApplicationController
  before_action :set_transaction_task
  before_action :set_comment, only: [ :update, :destroy ]
  authorize_resource

  def index
    @comments = @transaction_task.comments.includes(:user).order(created_at: :desc)
    render :index, formats: :json
  end

  def create
    @comment = @transaction_task.comments.build(comment_params)
    @comment.user = current_user

    if @comment.save
      render :create, formats: :json, status: :created
    else
      render json: { errors: @comment.errors.full_messages }, status: :unprocessable_entity
    end
  end

  def update
    if @comment.update(comment_params)
      render :update, formats: :json
    else
      render json: { errors: @comment.errors.full_messages }, status: :unprocessable_entity
    end
  end

  def destroy
    @comment.destroy
    head :no_content
  end

  private

  def set_transaction_task
    @transaction_task = TransactionTask.joins(:parent_transaction).accessible_by(current_ability).find(params[:transaction_task_id])
  end

  def set_comment
    @comment = @transaction_task.comments.find(params[:id])
  end

  def comment_params
    params.permit(:content)
  end
end
