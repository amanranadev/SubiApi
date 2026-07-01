json.extract! user_upload, :id, :user_id, :related_transaction_id, :ai_processing_status, :extraction_status, :ai_processing_result, :ai_processing_cached_at, :extraction_cached_at, :created_at, :updated_at

json.uploaded_by user_upload.user.full_name
json.related_transaction_address user_upload.related_transaction&.address

json.file user_upload.file.attached? ? user_upload.file_info_with_urls : nil
