class DocumentExtractionJob < ActiveJob::Base
  queue_as :default

  def perform(user_upload_id)
    user_upload = UserUpload.find(user_upload_id)
    user = user_upload.user
    file = nil

    # Check if processing has been cancelled
    if user_upload.reload.processing_cancelled?
      return
    end

    # Broadcast job started
    JobNotificationService.broadcast_job_started(
      self.class.name,
      job_id,
      user.id,
      {
        user_upload_id: user_upload_id,
        filename: user_upload.file.filename.to_s
      }
    )

    # Check if the file is attached
    unless user_upload.file.attached?
      raise StandardError, "File not found"
    end

    # Check if processing has been cancelled
    return if user_upload.reload.processing_cancelled?

    # Check if we already have cached extraction results
    if user_upload.extraction_cached?
      Rails.logger.info("Returning cached extraction for file: #{user_upload.file.filename}")

      # Check if processing has been cancelled before broadcasting (reload to get latest state)
      user_upload.reload
      return if user_upload.processing_cancelled?

      # Double-check right before broadcasting to prevent race conditions
      user_upload.reload
      return if user_upload.processing_cancelled?
      # Broadcast cached result
      JobNotificationService.broadcast_job_completed(
        self.class.name,
        job_id,
        user.id,
        {
          user_upload_id: user_upload_id,
          extracted_text: user_upload.cached_extracted_text,
          scanned: user_upload.scanned,
          cached: true
        }
      )
      return
    end

    # Check if extraction is already in progress to prevent duplicate jobs
    if user_upload.extracting?
      Rails.logger.info("Extraction already in progress for file: #{user_upload.file.filename}")

      # Check if processing has been cancelled before broadcasting
      user_upload.reload
      return if user_upload.processing_cancelled?
      # Broadcast that extraction is already in progress
      JobNotificationService.broadcast_job_completed(
        self.class.name,
        job_id,
        user.id,
        {
          user_upload_id: user_upload_id,
          status: "already_processing",
          message: "Extraction is already in progress for this file"
        }
      )
      return
    end

    # Mark as extracting
    user_upload.mark_extraction_in_progress!

    # Download the file to a temporary file
    file = Tempfile.new([ "extraction", File.extname(user_upload.file.filename.to_s) ])
    file.binmode
    file.write(user_upload.file.download)
    file.rewind

    # Set content type and original filename
    content_type = user_upload.file.content_type || "application/pdf"
    file.define_singleton_method(:content_type) { content_type }
    file.define_singleton_method(:original_filename) { user_upload.file.filename.to_s }

    # Initialize document extraction service
    extraction_service = DocumentExtractionService.new

    # Log the processing
    Rails.logger.info("Extracting text from uploaded file: #{user_upload.file.filename}")

    # Broadcast progress update
    JobNotificationService.broadcast_job_progress(
      self.class.name,
      job_id,
      user.id,
      {
        user_upload_id: user_upload_id,
        status: "extracting_text",
        message: "Extracting text from document..."
      }
    )

    # Extract text from the document
    result = extraction_service.extract_text(file)

    # Check if processing has been cancelled before caching
    if user_upload.reload.processing_cancelled?
      return
    end
    # Cache the extracted text atomically
    # This ensures that either all text is saved or none is saved
    user_upload.cache_extracted_text!(result[:text], scanned: result[:scanned])

    # Log the extraction method used for debugging
    Rails.logger.info("Text extraction method: #{result[:method]}")
    if result[:pages_processed] && result[:total_pages]
      Rails.logger.info("Page-by-page processing: #{result[:pages_processed]}/#{result[:total_pages]} pages processed")
    end

    # Log successful extraction
    Rails.logger.info("Successfully extracted text from file: #{user_upload.file.filename}")
    Rails.logger.info("Text length: #{result[:text].length} characters")
    Rails.logger.info("Scanned document: #{result[:scanned]}")

    # Automatically queue AI analysis job after successful extraction
    Rails.logger.info("Queuing AI analysis job for user_upload_id: #{user_upload_id}")

    # Check if processing has been cancelled before queuing AI analysis
    user_upload.reload
    return if user_upload.processing_cancelled?

    # Check if AI analysis can be queued to avoid duplicates
    if user_upload.can_queue_ai_analysis?
      # Double-check to ensure we don't queue duplicate AI analysis jobs
      user_upload.reload # Refresh from database to get latest state
      if user_upload.can_queue_ai_analysis?
        job = AiDocumentAnalysisJob.perform_later(user_upload_id)
        Rails.logger.info("AI analysis job queued automatically from DocumentExtractionJob - Job ID: #{job.job_id}, User Upload ID: #{user_upload_id}")
      else
        Rails.logger.info("AI analysis already queued or in progress - status: #{user_upload.ai_processing_status}")
      end
    else
      Rails.logger.info("AI analysis cannot be queued - status: #{user_upload.ai_processing_status}")
    end

    # Check if processing has been cancelled before broadcasting (reload to get latest state)
    user_upload.reload
    return if user_upload.processing_cancelled?

    # Double-check right before broadcasting to prevent race conditions
    user_upload.reload
    return if user_upload.processing_cancelled?
    # Broadcast job completed with result
    JobNotificationService.broadcast_job_completed(
      self.class.name,
      job_id,
      user.id,
      {
        user_upload_id: user_upload_id,
        extracted_text: result[:text],
        scanned: result[:scanned],
        method: result[:method],
        cached: false,
        message: "Text extraction completed. AI analysis job queued."
      }
    )

    # Log that we're about to trigger AI analysis
    Rails.logger.info("Text extraction completed, AI analysis job queued successfully")
    Rails.logger.info("User upload ID: #{user_upload_id} is ready for AI processing")

    # Check if processing has been cancelled before sending notifications
    return if user_upload.reload.processing_cancelled?

    # Send success notification
    send_extraction_success_notification(user_upload, result)

  rescue StandardError => e
    # Mark extraction as failed
    user_upload.mark_extraction_failed!

    Rails.logger.error("Error processing document extraction: #{e.message}")
    Rails.logger.error e.backtrace.join("\n")

    # Send failure notification
    send_extraction_failure_notification(user_upload, e.message)

    # Broadcast job failed
    JobNotificationService.broadcast_job_failed(
      self.class.name,
      job_id,
      user.id,
      e.message
    )

    raise e
  ensure
    # Close and delete the temporary file if it was created
    if file && !file.closed?
      file.close
      file.unlink
    end
  end

  private

  def send_extraction_success_notification(user_upload, result)
    user_upload.reload
    return if user_upload.processing_cancelled?

    # Send notification directly to the user
    user = user_upload.user

    user_upload.reload
    return if user_upload.processing_cancelled?
    # Send Slack/email notification for successful extraction
    DocumentExtractionCompletedNotification.with(
      user: user,
      user_upload_id: user_upload.id,
      filename: user_upload.file.filename.to_s,
      text_length: result[:text].length,
      scanned: result[:scanned],
      notification_data: {
        event_type: "document_extraction_completed",
        status: "success",
        user_id: user.id,
        user_email: user.email,
        user_name: user.name
      }
    ).deliver(user)
  end

  def send_extraction_failure_notification(user_upload, error_message)
    # Send notification directly to the user
    user = user_upload.user

    # Send Slack/email notification for failed extraction
    DocumentExtractionFailedNotification.with(
      user: user,
      user_upload_id: user_upload.id,
      filename: user_upload.file.filename.to_s,
      error_message: error_message,
      notification_data: {
        event_type: "document_extraction_failed",
        status: "error",
        user_id: user.id,
        user_email: user.email,
        user_name: user.name
      }
    ).deliver(user)
  end
end
