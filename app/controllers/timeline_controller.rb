class TimelineController < ApplicationController
  before_action :authenticate_user!
  before_action :set_transaction

  def confirm_trigger_date
    rule_id = params[:rule_id]
    trigger_date_str = params[:trigger_date]

    unless rule_id.present? && trigger_date_str.present?
      return render json: { error: "rule_id and trigger_date are required" }, status: :bad_request
    end

    begin
      trigger_date = Date.parse(trigger_date_str)
    rescue ArgumentError
      return render json: { error: "Invalid date format. Use YYYY-MM-DD" }, status: :bad_request
    end

    user_upload = @transaction.user_uploads.order(created_at: :desc).first
    unless user_upload
      return render json: { error: "No document found for this transaction" }, status: :not_found
    end

    transaction_analysis = user_upload.transaction_analysis
    unless transaction_analysis
      return render json: { error: "No analysis found for this transaction" }, status: :not_found
    end

    analysis_result = transaction_analysis.analysis_result || {}
    analysis_result["confirmed_trigger_dates"] ||= {}
    analysis_result["confirmed_trigger_dates"][rule_id] = trigger_date_str

    updated_analysis = recompute_timeline_with_trigger(
      analysis_result: analysis_result,
      rule_id: rule_id,
      trigger_date: trigger_date
    )

    transaction_analysis.update(analysis_result: updated_analysis)

    render json: {
      success: true,
      message: "Trigger date confirmed and timeline updated",
      timeline: {
        forms: updated_analysis["forms"] || [],
        dateClauses: updated_analysis["dateClauses"] || [],
        pendDate: updated_analysis["pendDate"],
        closeDate: updated_analysis["closeDate"]
      }
    }
  rescue => e
    Rails.logger.error("Failed to confirm trigger date: #{e.message}")
    render json: { error: "Failed to confirm trigger date: #{e.message}" }, status: :internal_server_error
  end

  private

  def set_transaction
    @transaction = current_user.transactions.find_by(id: params[:deal_id])
    unless @transaction
      render json: { error: "Transaction not found" }, status: :not_found
    end
  end

  def recompute_timeline_with_trigger(analysis_result:, rule_id:, trigger_date:)
    forms = analysis_result["forms"] || []

    forms.each do |form|
      tasks = form["tasks"] || []
      tasks.each do |task|
        if task["rule_id"] == rule_id
          due_date = task["dueDate"] || {}
          offset_days = due_date["offsetDays"] || 0
          offset_rule = due_date["offsetRule"] || "A"
          trigger_event = due_date["triggerEvent"] || "mutual_acceptance"

          require_relative "../services/ai/date_calculation_service"
          computed_date = DateCalculationService.compute_date_from_rule(
            {
              "triggerEvent" => trigger_event,
              "offsetDays" => offset_days,
              "offsetRule" => offset_rule
            },
            pend_date: trigger_date.strftime("%m-%d-%Y"),
            close_date: analysis_result["closeDate"],
            timezone: "America/Los_Angeles"
          )

          if computed_date
            task["dueDate"]["normalized"] = computed_date
            task["dueDate"]["resolutionStatus"] = "resolved"
            task["waiting_for_trigger"] = false
          end
        end
      end
    end

    analysis_result
  rescue => e
    Rails.logger.error("Failed to recompute timeline: #{e.message}")
    analysis_result
  end
end
