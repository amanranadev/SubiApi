class AddTeamToTransactions < ActiveRecord::Migration[8.0]
  def change
    add_reference :transactions, :team, null: true, foreign_key: true, type: :uuid
  end
end
