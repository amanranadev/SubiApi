class AddUserAndTeamToClients < ActiveRecord::Migration[8.0]
  def change
    add_reference :clients, :user, null: false, foreign_key: true, type: :uuid
    add_reference :clients, :team, null: true, foreign_key: true, type: :uuid
  end
end
