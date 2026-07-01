class AddTeamDescriptionToTeam < ActiveRecord::Migration[8.0]
  def change
    add_column :teams, :description, :text
    add_column :teams, :contact_email, :string
  end
end
