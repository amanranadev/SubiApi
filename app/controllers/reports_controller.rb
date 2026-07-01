class ReportsController < ApplicationController
  before_action :authenticate_user!

  def problem
    description = params[:description]
    form_data_raw = params[:formData] || params[:form_data] || {}
    ai_result_raw = params[:aiResult] || params[:ai_result] || nil
    extracted_text_raw = params[:extractedText] || params[:extracted_text] || nil

    form_data = begin
      if form_data_raw.is_a?(ActionController::Parameters)
        form_data_raw.to_unsafe_h
      elsif form_data_raw.is_a?(Hash)
        form_data_raw
      else
        {}
      end
    rescue => e
      Rails.logger.warn "Error converting form_data: #{e.message}"
      {}
    end

    ai_result = begin
      if ai_result_raw.is_a?(ActionController::Parameters)
        ai_result_raw.to_unsafe_h
      elsif ai_result_raw.is_a?(Hash)
        ai_result_raw
      else
        ai_result_raw
      end
    rescue => e
      Rails.logger.warn "Error converting ai_result: #{e.message}"
      nil
    end

    extracted_text = begin
      if extracted_text_raw.is_a?(ActionController::Parameters)
        extracted_text_raw.to_unsafe_h
      elsif extracted_text_raw.is_a?(Hash)
        extracted_text_raw
      else
        extracted_text_raw
      end
    rescue => e
      Rails.logger.warn "Error converting extracted_text: #{e.message}"
      nil
    end

    unless description.present?
      render json: { error: "Description is required" }, status: :unprocessable_entity
      return
    end

    user = current_user

    unless Rails.env.development?
      ProblemReportNotification.with(
        user: user,
        description: description,
        form_data: form_data,
        ai_result: ai_result,
        extracted_text: extracted_text
      ).deliver_later(user)
    end

    render json: { success: true, message: "Issue reported successfully" }, status: :ok
  rescue => e
    Rails.logger.error "Error in problem report: #{e.class.name} - #{e.message}"
    Rails.logger.error e.backtrace.join("\n")
    render json: { error: "Failed to report issue" }, status: :internal_server_error
  end

  private
end
