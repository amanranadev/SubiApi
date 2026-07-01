class FixClientsEmailUniqueIndexScopeToTeam < ActiveRecord::Migration[8.0]
  def change
    # The global unique index on email makes no sense in a multi-tenant system.
    # Multiple agents can work with the same client (same email) under different teams.
    # Replace the global unique index with one scoped to team_id.
    remove_index :clients, :email, name: "index_clients_on_email"
    add_index :clients, [ :email, :team_id ], unique: true, name: "index_clients_on_email_and_team_id"
  end
end
