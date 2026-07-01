class FileController < ApplicationController
  # POST /file/upload
  def upload
    upload_params = params.permit(:file, :filename, :transaction_category, :listing_type, :psa_type, :processor_version, :use_gemini_vision, :skip_cache)

    unless upload_params[:file].present?
      return render json: { error: "File is required" }, status: :bad_request
    end

    begin
      user_upload = current_user.user_uploads.new
      user_upload.file.attach(upload_params[:file])

      if user_upload.save
        metadata = upload_params.slice(:transaction_category, :listing_type, :psa_type, :processor_version, :use_gemini_vision, :skip_cache).to_h
        transaction_category = metadata["transaction_category"]&.upcase
        transaction_category = "PSA" if transaction_category.blank?

        # Route based on transaction category and processor version:
        # - LISTING: Always use built-in processor
        # - PSA + processor_version 2.0: Use built-in (extract text then AI)
        # - PSA + processor_version 2.5 or blank: Use 3rd party document processor
        job_id = nil
        processing = false
        if use_document_processor_for?(transaction_category, metadata["processor_version"])
          Rails.logger.info "[FileController] Using 3RD PARTY PROCESSOR for #{transaction_category || 'unknown'} document (upload_id: #{user_upload.id})"
          job = DocumentProcessorJob.perform_later(user_upload.id, metadata)
          job_id = job.job_id
          processing = true
          user_upload = poll_upload_until_complete_or_timeout(user_upload, 5, 0.2)
          message = user_upload.ai_processing_cached? ? "File uploaded successfully. Document processing completed." : "File uploaded successfully. Document processing started."
        else
          Rails.logger.info "[FileController] Using BUILT-IN PROCESSOR for #{transaction_category || 'unknown'} document (upload_id: #{user_upload.id})"
          DocumentExtractionJob.perform_later(user_upload.id)
          message = "File uploaded successfully. Document extraction started."
        end

        file_payload = {
          id: user_upload.id,
          uri: user_upload.id,
          mime_type: upload_params[:file].content_type,
          original_filename: upload_params[:file].original_filename,
          filename: upload_params[:filename] || upload_params[:file].original_filename,
          file_info: user_upload.file_info_with_urls
        }
        if processing
          file_payload[:extraction_status] = user_upload.extraction_status
          file_payload[:ai_processing_status] = user_upload.ai_processing_status
          file_payload[:ai_processing_error_message] = user_upload.ai_processing_error_message
          file_payload[:extracted_text] = user_upload.extracted_text
          file_payload[:extracted_text_length] = user_upload.extracted_text&.length || 0
          file_payload[:scanned] = user_upload.scanned
          file_payload[:extraction_cached_at] = user_upload.extraction_cached_at
          file_payload[:ai_processing_cached_at] = user_upload.ai_processing_cached_at
        end
        response = {
          success: true,
          file: file_payload,
          message: message
        }
        response[:job_id] = job_id if job_id
        response[:processing] = processing if processing
        render json: response
      else
        render json: { error: user_upload.errors.full_messages.join(", ") }, status: :unprocessable_entity
      end
    rescue StandardError => e
      Rails.logger.error("Error uploading file: #{e.message}")
      render json: { error: e.message }, status: :internal_server_error
    end
  end

  # POST /file/:id/extract
  def extract
    user_upload_id = params[:id]

    begin
      user_upload = UserUpload.accessible_by(current_ability, :show).find(user_upload_id)

      if user_upload.extraction_cached?
        render json: {
          success: true,
          message: "Text already extracted",
          extracted_text: user_upload.extracted_text,
          scanned: user_upload.scanned
        }
      else
        # Trigger document extraction job
        DocumentExtractionJob.perform_later(user_upload_id)

        render json: {
          success: true,
          message: "Document extraction started"
        }
      end
    rescue ActiveRecord::RecordNotFound
      render json: { error: "File not found" }, status: :not_found
    rescue StandardError => e
      Rails.logger.error("Error starting extraction: #{e.message}")
      render json: { error: e.message }, status: :internal_server_error
    end
  end

  # POST /file/:id/analyze
  def analyze
    user_upload_id = params[:id]
    metadata = params.permit(:transaction_category, :listing_type, :psa_type, :use_evidence_based_processing, :processor_version, :use_gemini_vision, :skip_cache).to_h

    # Evidence-based processing is ON by default (only applies to legacy flow)
    # Set DISABLE_EVIDENCE_BASED_PROCESSING=true in env to disable globally
    # Or pass use_evidence_based_processing: false in the request to disable per-request
    if ENV["DISABLE_EVIDENCE_BASED_PROCESSING"] == "true"
      metadata["use_evidence_based_processing"] = false unless metadata.key?("use_evidence_based_processing")
    end

    # Convert string "true"/"false" to boolean if needed
    if metadata["use_evidence_based_processing"].is_a?(String)
      metadata["use_evidence_based_processing"] = ActiveModel::Type::Boolean.new.cast(metadata["use_evidence_based_processing"])
    end

    begin
      user_upload = UserUpload.accessible_by(current_ability, :show).find(user_upload_id)

      if user_upload.ai_processing_cached?
        return render json: {
          success: true,
          message: "AI analysis already completed",
          transaction_data: user_upload.cached_ai_processing_result
        }
      end

      if user_upload.ai_processing_status == "processing"
        return render json: {
          success: true,
          message: "AI analysis already in progress"
        }
      end

      transaction_category = metadata["transaction_category"]&.upcase
      if transaction_category.blank? && user_upload.related_transaction.present?
        transaction_category = user_upload.related_transaction.transaction_category
        metadata["transaction_category"] = transaction_category
      end
      if transaction_category.blank? && metadata["processor_version"].to_s == "2.5"
        transaction_category = "PSA"
        metadata["transaction_category"] = transaction_category
      end

      # Route based on transaction category and processor version (same as upload)
      if use_document_processor_for?(transaction_category, metadata["processor_version"])
        Rails.logger.info "[FileController#analyze] Using 3RD PARTY PROCESSOR for #{transaction_category || 'unknown'} document (upload_id: #{user_upload_id})"
        job = DocumentProcessorJob.perform_later(user_upload_id, metadata)
        user_upload = poll_upload_until_complete_or_timeout(user_upload, 5, 0.2)

        if user_upload.ai_processing_cached?
          return render json: {
            success: true,
            message: "Document processing completed",
            transaction_data: user_upload.cached_ai_processing_result,
            cached: true
          }
        end

        render json: {
          success: true,
          message: "Document processing started",
          job_id: job.job_id,
          processing: true
        }
      else
        Rails.logger.info "[FileController#analyze] Using BUILT-IN PROCESSOR for #{transaction_category || 'unknown'} document (upload_id: #{user_upload_id})"
        # Legacy flow: Requires extraction first
        unless user_upload.extraction_cached?
          return render json: {
            error: "Document text must be extracted before AI analysis",
            extraction_status: user_upload.extraction_status
          }, status: :unprocessable_entity
        end

        # Trigger AI analysis job with metadata
        AiDocumentAnalysisJob.perform_later(user_upload_id, metadata)

        render json: {
          success: true,
          message: "AI analysis started"
        }
      end
    rescue ActiveRecord::RecordNotFound
      render json: { error: "File not found" }, status: :not_found
    rescue StandardError => e
      Rails.logger.error("Error starting AI analysis: #{e.message}")
      render json: { error: e.message }, status: :internal_server_error
    end
  end

  # GET /files/:filename
  def serve
    # The filename parameter is now the UserUpload ID
    user_upload_id = params[:filename]

    begin
      # Find the UserUpload record using CanCanCan's accessible_by
      user_upload = UserUpload.accessible_by(current_ability, :show).find(user_upload_id)
      # Check if the file is attached
      if user_upload.file.attached?
        # Serve the file using signed URLs
        render json: {
          url: user_upload.file_signed_url,
          download_url: user_upload.file_download_url,
          file_info: user_upload.file_info_with_urls
        }, status: :ok
      else
        render json: { error: "File not found" }, status: :not_found
      end
    rescue ActiveRecord::RecordNotFound
      render json: { error: "File not found" }, status: :not_found
    end
  end

  # GET /file/:id/status
  def status
    user_upload_id = params[:id]

    begin
      user_upload = UserUpload.accessible_by(current_ability, :show).find(user_upload_id)

      file_payload = {
            id: user_upload.id,
            filename: user_upload.file.filename,
            extraction_status: user_upload.extraction_status,
            ai_processing_status: user_upload.ai_processing_status,
            ai_processing_error_message: user_upload.ai_processing_error_message,
            extracted_text: user_upload.extracted_text,
            extracted_text_length: user_upload.extracted_text&.length || 0,
            scanned: user_upload.scanned,
            extraction_cached_at: user_upload.extraction_cached_at,
            ai_processing_cached_at: user_upload.ai_processing_cached_at
          }
      file_payload[:analysis_status] = user_upload.ai_processing_status
      file_payload[:transaction_data] = user_upload.cached_ai_processing_result if user_upload.ai_processing_cached?

      render json: {
          success: true,
          file: file_payload
        }
    rescue ActiveRecord::RecordNotFound
      render json: { error: "File not found" }, status: :not_found
    rescue StandardError => e
      Rails.logger.error("Error getting file status: #{e.message}")
      render json: { error: e.message }, status: :internal_server_error
    end
  end

  # GET /file/processor/health
  def processor_health
    disabled = ENV["DISABLE_3RD_PARTY_DOCUMENT_PROCESSOR"] == "true"

    if disabled
      return render json: {
        enabled: false,
        message: "3rd party document processor is disabled. Set DISABLE_3RD_PARTY_DOCUMENT_PROCESSOR=false to enable."
      }
    end

    begin
      service = DocumentProcessorService.new
      health = service.health_check

      render json: {
        enabled: true,
        api_url: ENV.fetch("DOCUMENT_PROCESSOR_API_URL", "http://35.226.97.168:8000"),
        routing: {
          psa: "3rd party document processor",
          listing: "Built-in AI processor"
        },
        health: health
      }
    rescue DocumentProcessorService::ProcessingError => e
      render json: {
        enabled: true,
        error: e.message
      }, status: :service_unavailable
    end
  end

  private

  def poll_upload_until_complete_or_timeout(user_upload, max_attempts, interval_seconds)
    max_attempts.times do
      sleep(interval_seconds)
      user_upload.reload
      return user_upload if user_upload.ai_processing_cached?
    end
    user_upload.reload
  end

  # Check if 3rd party document processor should be used
  # - LISTING: Always built-in processor
  # - PSA + processor_version "2.0": Built-in (extract text then AI)
  # - PSA + processor_version "2.5" or blank: 3rd party processor
  # Set DISABLE_3RD_PARTY_DOCUMENT_PROCESSOR=true to disable 3rd party completely
  def use_document_processor_for?(transaction_category, processor_version = nil)
    if ENV["DISABLE_3RD_PARTY_DOCUMENT_PROCESSOR"] == "true"
      Rails.logger.info "[FileController] 3rd party processor DISABLED via env var"
      return false
    end

    is_psa = transaction_category == "PSA"
    use_third_party = is_psa && processor_version.to_s != "2.0"

    Rails.logger.info "[FileController] transaction_category=#{transaction_category.inspect}, processor_version=#{processor_version.inspect}, use_third_party=#{use_third_party}"

    if use_third_party
      Rails.logger.info "[FileController] → Routing to 3RD PARTY PROCESSOR"
    else
      Rails.logger.info "[FileController] → Routing to BUILT-IN PROCESSOR"
    end

    use_third_party
  end
end
