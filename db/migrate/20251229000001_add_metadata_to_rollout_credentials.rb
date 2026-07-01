# frozen_string_literal: true

class AddMetadataToRolloutCredentials < ActiveRecord::Migration[8.0]
  def change
    add_column :rollout_credentials, :metadata, :jsonb, default: {}, null: false
  end
end
