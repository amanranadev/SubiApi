module Transactions
  class UserUploadsController < ApplicationController
    before_action :set_transaction

    def create
      return if performed? || @transaction.nil?

      uploaded_file = params[:file]
      unless uploaded_file
        return render json: { error: "File is required" }, status: :unprocessable_entity
      end

      authorize! :update, @transaction

      reprocess = ActiveModel::Type::Boolean.new.cast(params[:reprocess]) || false

      # Create a new UserUpload record and attach the file (like FileController does)
      user_upload = current_user.user_uploads.new
      user_upload.related_transaction = @transaction

      # Set statuses before attaching file
      if reprocess
        user_upload.ai_processing_status = :not_processed
        user_upload.extraction_status = :pending
      end

      # Attach the file
      user_upload.file.attach(uploaded_file)

      unless user_upload.save
        return render json: { error: user_upload.errors.full_messages.join(", ") }, status: :unprocessable_entity
      end

      job_id = nil

      # Always trigger document extraction job for new uploads
      job = DocumentExtractionJob.perform_later(user_upload.id)
      job_id = job&.job_id

      render json: {
        transactionId: @transaction.id,
        userUploadId: user_upload.id,
        jobId: job_id,
        reprocess: reprocess
      }, status: :created
    rescue CanCan::AccessDenied
      render json: { error: "Access denied" }, status: :forbidden
    rescue ActiveRecord::RecordInvalid => e
      Rails.logger.error("Validation failed for user upload: #{e.message}")
      Rails.logger.error(e.record.errors.full_messages.join(", "))
      render json: { error: e.record.errors.full_messages.join(", ") }, status: :unprocessable_entity
    rescue StandardError => e
      Rails.logger.error("Failed to create user upload for transaction #{@transaction&.id}: #{e.message}")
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
  end
end
