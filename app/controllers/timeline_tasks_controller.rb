class TimelineTasksController < ApplicationController
  before_action :authenticate_user!
  before_action :set_transaction

  # POST /tasks/:deal_id/complete
  def complete
    rule_id = params[:rule_id]

    unless rule_id.present?
      return render json: { error: "rule_id is required" }, status: :bad_request
    end

    # Mark the task as complete in the analysis result
    user_upload = @transaction.user_uploads.order(created_at: :desc).first
    if user_upload&.transaction_analysis
      analysis_result = user_upload.transaction_analysis.analysis_result || {}
      analysis_result["completed_tasks"] ||= []
      analysis_result["completed_tasks"] << rule_id unless analysis_result["completed_tasks"].include?(rule_id)
      user_upload.transaction_analysis.update(analysis_result: analysis_result)
    end

    # Optionally create or update a transaction_task record
    # Find or create a transaction task for this rule
    task_name = get_task_name_from_rule_id(rule_id)
    transaction_task = @transaction.transaction_tasks.find_or_initialize_by(
      name: task_name,
      transaction_task_type: "FORM"
    )

    transaction_task.status = :COMPLETED
    transaction_task.completed_at = Time.current
    transaction_task.save

    render json: {
      success: true,
      message: "Task marked as complete",
      task: {
        id: transaction_task.id,
        name: transaction_task.name,
        status: transaction_task.status,
        completed_at: transaction_task.completed_at
      }
    }
  rescue => e
    Rails.logger.error("Failed to mark task complete: #{e.message}")
    Rails.logger.error(e.backtrace.join("\n"))
    render json: { error: "Failed to mark task complete: #{e.message}" }, status: :internal_server_error
  end

  private

  def set_transaction
    @transaction = current_user.transactions.find_by(id: params[:deal_id])
    unless @transaction
      render json: { error: "Transaction not found" }, status: :not_found
    end
  end

  def get_task_name_from_rule_id(rule_id)
    # Extract task name from rule_id
    # Rule IDs are like: "21_residential_psa__23_firpta__c50e0434fd"
    # We can extract a readable name from this
    parts = rule_id.split("__")
    if parts.length >= 2
      # Take the last meaningful part before the hash
      parts[-2].gsub("_", " ").titleize
    else
      rule_id.gsub("_", " ").titleize
    end
  end
end
