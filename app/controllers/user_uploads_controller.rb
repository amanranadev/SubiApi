class UserUploadsController < ApplicationController
  def index
    begin
      @user_uploads = UserUpload.accessible_by(current_ability, :show)
                                .includes(:user, :related_transaction)
                                .order(created_at: :desc)

      if params[:search].present?
        search_term = "%#{params[:search]}%"
        @user_uploads = @user_uploads.joins(:related_transaction)
                                   .where("transactions.address ILIKE ? OR user_uploads.id::text ILIKE ?",
                                          search_term, search_term)
      end

      if params[:status].present?
        case params[:status]
        when "processed"
          @user_uploads = @user_uploads.where(ai_processing_status: :completed)
        when "processing"
          @user_uploads = @user_uploads.where(ai_processing_status: :processing)
        when "failed"
          @user_uploads = @user_uploads.where(ai_processing_status: :failed)
        when "pending"
          @user_uploads = @user_uploads.where(ai_processing_status: :not_processed)
        end
      end

      render "index", formats: :json
    rescue StandardError => e
      Rails.logger.error("Error fetching user uploads: #{e.message}")
      render json: { error: e.message }, status: :internal_server_error
    end
  end

  def show
    begin
      @user_upload = UserUpload.accessible_by(current_ability, :show).find(params[:id])
      render "show", formats: :json
    rescue ActiveRecord::RecordNotFound
      render json: { error: "User upload not found" }, status: :not_found
    rescue CanCan::AccessDenied
      render json: { error: "Access denied" }, status: :forbidden
    rescue StandardError => e
      Rails.logger.error("Error fetching user upload: #{e.message}")
      render json: { error: e.message }, status: :internal_server_error
    end
  end

  def destroy
    begin
      @user_upload = UserUpload.accessible_by(current_ability, :destroy).find(params[:id])

      if @user_upload.destroy
        render json: { message: "User upload deleted successfully" }, status: :ok
      else
        render json: { error: "Failed to delete user upload" }, status: :unprocessable_entity
      end
    rescue ActiveRecord::RecordNotFound
      render json: { error: "User upload not found" }, status: :not_found
    rescue CanCan::AccessDenied
      render json: { error: "Access denied" }, status: :forbidden
    rescue StandardError => e
      Rails.logger.error("Error deleting user upload: #{e.message}")
      render json: { error: e.message }, status: :internal_server_error
    end
  end

  def pending
    begin
      # Fetch user uploads that have completed AI processing but are not yet associated with a transaction
      user_uploads = UserUpload.accessible_by(current_ability, :show)
                                .includes(:user)
                                .where(ai_processing_status: :completed, related_transaction_id: nil)
                                .order(created_at: :desc)

      # Pagination parameters
      page = params[:page] || 1
      per_page = params[:per_page] || 20

      @pagy, @user_uploads = pagy(user_uploads, items: per_page, page: page, overflow: :last_page)

      render "pending", formats: :json
    rescue StandardError => e
      Rails.logger.error("Error fetching pending user uploads: #{e.message}")
      render json: { error: e.message }, status: :internal_server_error
    end
  end

  def cancel
    begin
      @user_upload = UserUpload.accessible_by(current_ability, :destroy).find(params[:id])

      result = UploadCancellationService.cancel(@user_upload)

      if result[:success]
        render json: { message: result[:message] }, status: :ok
      else
        render json: { error: result[:error] }, status: :unprocessable_entity
      end
    rescue ActiveRecord::RecordNotFound
      render json: { error: "User upload not found" }, status: :not_found
    rescue CanCan::AccessDenied
      render json: { error: "Access denied" }, status: :forbidden
    rescue StandardError => e
      Rails.logger.error("Error cancelling user upload: #{e.message}")
      render json: { error: e.message }, status: :internal_server_error
    end
  end

  def by_filename
    begin
      filename = params[:filename]

      # Try to find by ID first (in case filename is actually an ID)
      user_upload = UserUpload.accessible_by(current_ability, :show).find_by(id: filename)

      # If not found by ID, try to find by filename
      user_upload ||= UserUpload.accessible_by(current_ability, :show)
                                .joins("INNER JOIN active_storage_attachments ON active_storage_attachments.record_id = user_uploads.id AND active_storage_attachments.record_type = 'UserUpload'")
                                .joins("INNER JOIN active_storage_blobs ON active_storage_blobs.id = active_storage_attachments.blob_id")
                                .where("active_storage_blobs.filename = ?", filename)
                                .first

      unless user_upload
        render json: { error: "User upload not found" }, status: :not_found
        return
      end

      # Return user upload with signed S3 URL
      render json: {
        id: user_upload.id,
        filename: user_upload.file.filename.to_s,
        file: {
          url: user_upload.file_signed_url,
          download_url: user_upload.file_download_url,
          content_type: user_upload.file.content_type,
          filename: user_upload.file.filename.to_s
        },
        ai_processing_status: user_upload.ai_processing_status,
        ai_processing_error_message: user_upload.ai_processing_error_message,
        extraction_status: user_upload.extraction_status,
        created_at: user_upload.created_at
      }, status: :ok
    rescue ActiveRecord::RecordNotFound
      render json: { error: "User upload not found" }, status: :not_found
    rescue CanCan::AccessDenied
      render json: { error: "Access denied" }, status: :forbidden
    rescue StandardError => e
      Rails.logger.error("Error fetching user upload by filename: #{e.message}")
      render json: { error: e.message }, status: :internal_server_error
    end
  end
end
