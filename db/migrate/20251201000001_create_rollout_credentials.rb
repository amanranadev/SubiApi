# frozen_string_literal: true

class CreateRolloutCredentials < ActiveRecord::Migration[8.0]
  def change
    create_table :rollout_credentials, id: :uuid do |t|
      t.references :user, null: false, foreign_key: true, type: :uuid
      t.string :credential_id, null: false
      t.string :app_key, null: false

      t.timestamps
    end

    add_index :rollout_credentials, [ :user_id, :credential_id ], unique: true
    add_index :rollout_credentials, :app_key
  end
end
