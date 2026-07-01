class AddAiProcessingCacheToUserUploads < ActiveRecord::Migration[8.0]
  def change
    add_column :user_uploads, :ai_processing_result, :json
    add_column :user_uploads, :ai_processing_cached_at, :datetime
    add_column :user_uploads, :ai_processing_status, :integer, default: 0
  end
end
