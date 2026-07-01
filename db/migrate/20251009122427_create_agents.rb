class CreateAgents < ActiveRecord::Migration[8.0]
  def change
    create_table :agents, id: :uuid do |t|
      t.references :user, null: false, foreign_key: true, type: :uuid
      t.string :agent_name
      t.string :brokerage_name
      t.string :name_of_team
      t.string :managing_broker_name
      t.string :managing_broker_phone
      t.string :phone
      t.string :email
      t.string :website
      t.string :license
      t.text :socials

      t.timestamps
    end

    add_index :agents, :email
    add_index :agents, :license
  end
end
