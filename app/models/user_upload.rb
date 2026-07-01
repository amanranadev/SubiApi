class UserUpload < ApplicationRecord
  belongs_to :user
  belongs_to :related_transaction, class_name: "Transaction", optional: true
  has_one_attached :file

  # Explicit type declaration for the enum attributes
  attribute :ai_processing_status, :integer, default: 0
  attribute :extraction_status, :integer, default: 0

  # Enum for AI processing status
  enum :ai_processing_status, {
    not_processed: 0,
    processing: 1,
    completed: 2,
    failed: 3
  }

  # Enum for document extraction status
  enum :extraction_status, {
    pending: 0,
    extracting: 1,
    extracted: 2,
    extraction_failed: 3
  }

  # Check if AI processing is cached and valid
  def ai_processing_cached?
    return false if processing_cancelled?
    completed? && ai_processing_result.present? && ai_processing_cached_at.present?
  end

  # Check if document extraction is cached and valid
  def extraction_cached?
    return false if processing_cancelled?
    extracted? && extracted_text.present? && extraction_cached_at.present?
  end

  # Get cached AI processing result
  def cached_ai_processing_result
    return nil if processing_cancelled?
    return nil unless ai_processing_cached?
    ai_processing_result
  end

  # Get cached extracted text
  def cached_extracted_text
    return nil if processing_cancelled?
    return nil unless extraction_cached?
    extracted_text
  end

  # Cache AI processing result
  def cache_ai_processing_result!(result)
    update!(
      ai_processing_result: result,
      ai_processing_cached_at: Time.current,
      ai_processing_status: :completed
    )
  end

  # Cache extracted text
  def cache_extracted_text!(text, scanned: false)
    update!(
      extracted_text: text,
      scanned: scanned,
      extraction_cached_at: Time.current,
      extraction_status: :extracted
    )
  end

  # Mark AI processing as in progress
  def mark_ai_processing_in_progress!
    update!(ai_processing_status: :processing)
  end

  # Mark AI processing as failed (optionally store error message for API/UI)
  def mark_ai_processing_failed!(error_message = nil)
    attrs = { ai_processing_status: :failed }
    attrs[:ai_processing_error_message] = error_message.to_s.presence if error_message
    update!(attrs)
  end

  # Mark extraction as in progress
  def mark_extraction_in_progress!
    update!(extraction_status: :extracting)
  end

  # Mark extraction as failed
  def mark_extraction_failed!
    update!(extraction_status: :extraction_failed)
  end

  # Check if AI analysis can be queued
  def can_queue_ai_analysis?
    extraction_cached? && ai_processing_status == "not_processed"
  end

  # Check if AI analysis is ready to start
  def ready_for_ai_analysis?
    extraction_cached? && !ai_processing_cached?
  end

  # Get signed URL for file download/viewing
  def file_signed_url(expires_in: 1.hour)
    return nil unless file.attached?

    # Generate a signed URL that expires in the specified time
    if file.blob.service.class.name == "ActiveStorage::Service::S3Service"
      # Use S3 service directly to generate signed URLs
      file.blob.service.url(
        file.blob.key,
        expires_in: expires_in,
        filename: file.filename,
        disposition: "inline",
        content_type: file.content_type
      )
    else
      # For non-S3 services (like Disk in tests), use Rails URL helpers
      Rails.application.routes.url_helpers.rails_blob_url(file, expires_in: expires_in)
    end
  end

  # Get signed URL for direct download
  def file_download_url(expires_in: 1.hour)
    return nil unless file.attached?

    # Generate a signed URL for direct download
    if file.blob.service.class.name == "ActiveStorage::Service::S3Service"
      # Use S3 service directly to generate signed URLs
      file.blob.service.url(
        file.blob.key,
        expires_in: expires_in,
        filename: file.filename,
        disposition: "attachment",
        content_type: file.content_type
      )
    else
      # For non-S3 services (like Disk in tests), use Rails URL helpers
      Rails.application.routes.url_helpers.rails_blob_url(file, disposition: "attachment", expires_in: expires_in)
    end
  end

  # Get file information with signed URLs
  def file_info_with_urls(expires_in: 1.hour)
    return nil unless file.attached?

    {
      filename: file.filename,
      content_type: file.content_type,
      byte_size: file.byte_size,
      url: safe_file_url { file_signed_url(expires_in: expires_in) },
      download_url: safe_file_url { file_download_url(expires_in: expires_in) },
      created_at: file.created_at
    }
  end

  private

  def safe_file_url
    yield
  rescue => e
    Rails.logger.error "Failed to generate file URL for UserUpload #{id}: #{e.class} - #{e.message}"
    nil
  end

  public

  # Check if processing has been cancelled
  def processing_cancelled?
    processing_cancelled == true
  end

  # Cancel processing and clean up data
  def cancel_processing!
    # Use update_columns to bypass callbacks and ensure immediate database update
    update_columns(
      processing_cancelled: true,
      extracted_text: nil,
      ai_processing_result: nil,
      extraction_cached_at: nil,
      ai_processing_cached_at: nil,
      updated_at: Time.current
    )

    # Reload to ensure we have the latest state
    reload

    # Purge the attached file
    file.purge if file.attached?
  end
end
