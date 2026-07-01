module UserUploads
  class TransactionAnalysesController < ApplicationController
    before_action :set_user_upload

    # GET /user_uploads/:user_upload_id/transaction_analysis
    def show
      # Check if we have cached analysis results
      if @user_upload.ai_processing_cached?
        Rails.logger.info("Returning cached analysis for file: #{@user_upload.file.filename}")
        return render json: {
          success: true,
          status: 200,
          transactionData: @user_upload.cached_ai_processing_result,
          cached: true
        }
      end

      # Check if analysis is currently processing
      if @user_upload.processing?
        return render json: {
          success: true,
          status: 202,
          message: "Analysis is currently being processed. You will be notified when complete.",
          processing: true,
          user_upload_id: @user_upload.id
        }
      end

      # Check if extraction is not yet completed
      unless @user_upload.extracted?
        return render json: {
          success: true,
          status: 202,
          message: "Analysis is currently being processed. You will be notified when complete.",
          processing: true,
          user_upload_id: @user_upload.id,
          extraction_status: @user_upload.extraction_status
        }
      end

      # Check if AI analysis is queued but not yet started
      if @user_upload.ready_for_ai_analysis?
        return render json: {
          success: true,
          status: 202,
          message: "Document extracted. AI analysis is queued and will start shortly.",
          processing: true,
          user_upload_id: @user_upload.id,
          extraction_status: @user_upload.extraction_status,
          ai_processing_status: @user_upload.ai_processing_status
        }
      end

      # No analysis exists yet
      render json: {
        success: false,
        status: 404,
        message: "No analysis found. Use POST to start analysis."
      }, status: :not_found
    end

    # POST /user_uploads/:user_upload_id/transaction_analysis
    def create
      # Check if analysis is already cached
      if @user_upload.ai_processing_cached?
        return render json: {
          success: true,
          status: 200,
          transactionData: @user_upload.cached_ai_processing_result,
          cached: true
        }
      end

      # Check if analysis is currently processing or can be queued
      unless @user_upload.can_queue_ai_analysis?
        if @user_upload.processing?
          return render json: {
            success: true,
            status: 202,
            message: "Analysis is already being processed. You will be notified when complete.",
            processing: true,
            user_upload_id: @user_upload.id
          }
        else
          return render json: {
            success: false,
            status: 400,
            message: "Analysis cannot be queued. Status: #{@user_upload.ai_processing_status}"
          }, status: :bad_request
        end
      end

      # Queue the background job for AI processing
      begin
        # Double-check to ensure we don't queue duplicate AI analysis jobs
        @user_upload.reload # Refresh from database to get latest state
        unless @user_upload.can_queue_ai_analysis?
          return render json: {
            success: false,
            status: 400,
            message: "Analysis cannot be queued. Another job may have been queued.",
            user_upload_id: @user_upload.id
          }, status: :bad_request
        end

        job = AiDocumentAnalysisJob.perform_later(@user_upload.id)

        Rails.logger.info("AI analysis job queued manually via controller - Job ID: #{job.job_id}, User Upload ID: #{@user_upload.id}")

        # Return immediate response indicating job has been queued
        render json: {
          success: true,
          status: 202,
          message: "Document analysis has been queued. You will be notified when complete.",
          processing: true,
          job_id: job.job_id,
          user_upload_id: @user_upload.id
        }
      rescue StandardError => e
        Rails.logger.error("Error queuing PSA data analysis: #{e.message}")
        render json: { error: e.message }, status: :internal_server_error
      end
    end

    private

    def set_user_upload
      @user_upload = UserUpload.accessible_by(current_ability, :manage).find(params[:user_upload_id])

      # Check if the file is attached
      unless @user_upload.file.attached?
        render json: { error: "File not found" }, status: :not_found
        nil
      end
    rescue ActiveRecord::RecordNotFound
      render json: { error: "File not found" }, status: :not_found
    end
  end
end
