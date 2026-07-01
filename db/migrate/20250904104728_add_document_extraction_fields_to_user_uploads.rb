class AddDocumentExtractionFieldsToUserUploads < ActiveRecord::Migration[8.0]
  def change
    add_column :user_uploads, :extracted_text, :text
    add_column :user_uploads, :extraction_status, :integer, default: 0
    add_column :user_uploads, :scanned, :boolean, default: false
    add_column :user_uploads, :extraction_cached_at, :datetime

    add_index :user_uploads, :extraction_status
  end
end
