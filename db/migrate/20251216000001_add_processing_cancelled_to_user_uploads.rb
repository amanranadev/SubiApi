class AddProcessingCancelledToUserUploads < ActiveRecord::Migration[8.0]
  def up
    unless column_exists?(:user_uploads, :processing_cancelled)
      add_column :user_uploads, :processing_cancelled, :boolean, default: false, null: false
    end

    unless index_exists?(:user_uploads, :processing_cancelled)
      add_index :user_uploads, :processing_cancelled
    end
  end

  def down
    if index_exists?(:user_uploads, :processing_cancelled)
      remove_index :user_uploads, :processing_cancelled
    end

    if column_exists?(:user_uploads, :processing_cancelled)
      remove_column :user_uploads, :processing_cancelled
    end
  end
end
