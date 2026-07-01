# frozen_string_literal: true

class AddAiProcessingErrorMessageToUserUploads < ActiveRecord::Migration[8.0]
  def change
    add_column :user_uploads, :ai_processing_error_message, :string
  end
end
