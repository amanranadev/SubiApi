module Transactions
  class ReprocessesController < ApplicationController
    before_action :set_transaction
    before_action :set_user_upload

    def create
      return if performed? || @transaction.nil? || @user_upload.nil?

      authorize! :update, @transaction
      authorize! :update, @user_upload

      # Check if a new file is provided for replacement
      if params[:file].present?
        # Replace the existing file
        @user_upload.file.attach(params[:file])
      end

      # Reset statuses for reprocessing
      @user_upload.update(
        ai_processing_status: :not_processed,
        extraction_status: :pending,
        extracted_text: nil,
        extraction_cached_at: nil,
        ai_processing_result: nil,
        ai_processing_cached_at: nil
      )

      # Trigger document extraction job
      job = DocumentExtractionJob.perform_later(@user_upload.id)
      job_id = job&.job_id

      render json: {
        transactionId: @transaction.id,
        userUploadId: @user_upload.id,
        jobId: job_id,
        reprocess: true
      }, status: :created
    rescue CanCan::AccessDenied
      render json: { error: "Access denied" }, status: :forbidden
    rescue ActiveRecord::RecordInvalid => e
      Rails.logger.error("Validation failed for reprocess: #{e.message}")
      Rails.logger.error(e.record.errors.full_messages.join(", "))
      render json: { error: e.record.errors.full_messages.join(", ") }, status: :unprocessable_entity
    rescue StandardError => e
      Rails.logger.error("Failed to reprocess user upload #{@user_upload&.id}: #{e.message}")
      Rails.logger.error(e.backtrace.join("\n"))
      render json: { error: e.message }, status: :internal_server_error
    end

    private

    def set_transaction
      transaction_id = params[:transaction_id] || params[:id]
      @transaction = Transaction.accessible_by(current_ability).find(transaction_id)
    rescue ActiveRecord::RecordNotFound
      render json: { error: "Transaction not found" }, status: :not_found
    end

    def set_user_upload
      user_upload_id = params[:user_upload_id] || params[:id]
      @user_upload = UserUpload.accessible_by(current_ability).find(user_upload_id)

      # Verify the user upload belongs to the transaction
      unless @user_upload.related_transaction_id == @transaction.id
        render json: { error: "User upload does not belong to this transaction" }, status: :unprocessable_entity
      end
    rescue ActiveRecord::RecordNotFound
      render json: { error: "User upload not found" }, status: :not_found
    end
  end
end
