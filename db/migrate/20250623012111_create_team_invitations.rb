class CreateTeamInvitations < ActiveRecord::Migration[8.0]
  def change
    create_table :team_invitations, id: :uuid do |t|
      t.string :email, null: false
      t.integer :role, null: false, default: 0
      t.uuid :team_id, null: false
      t.string :token, null: false
      t.integer :status, null: false, default: 0
      t.uuid :user_id

      t.timestamps
    end

    add_index :team_invitations, :token, unique: true
    add_index :team_invitations, :email
    add_index :team_invitations, :team_id

    add_foreign_key :team_invitations, :teams
    add_foreign_key :team_invitations, :users, column: :user_id, null: true
  end
end
