class ConvertTablesToUuid < ActiveRecord::Migration[8.0]
  def change
    # Drop all existing tables with force: true to cascade the drops to dependent tables
    execute "SET session_replication_role = 'replica';"

    # Drop tables in reverse order of dependencies
    drop_table :jwt_denylists, if_exists: true, force: :cascade
    drop_table :team_users, if_exists: true, force: :cascade
    drop_table :teams, if_exists: true, force: :cascade
    drop_table :user_emails, if_exists: true, force: :cascade
    drop_table :transaction_tasks, if_exists: true, force: :cascade
    drop_table :tasks_transactions, if_exists: true, force: :cascade
    drop_table :tasks_listing_types, if_exists: true, force: :cascade
    drop_table :tasks_purchase_and_sale_agreement_types, if_exists: true, force: :cascade
    drop_table :transactions, if_exists: true, force: :cascade
    drop_table :tasks, if_exists: true, force: :cascade
    drop_table :users, if_exists: true, force: :cascade
    drop_table :clients, if_exists: true, force: :cascade
    drop_table :subscription_plans, if_exists: true, force: :cascade
    drop_table :transaction_task_statuses, if_exists: true, force: :cascade
    drop_table :transaction_task_types, if_exists: true, force: :cascade
    drop_table :listing_types, if_exists: true, force: :cascade
    drop_table :purchase_and_sale_agreement_types, if_exists: true, force: :cascade
    drop_table :transaction_categories, if_exists: true, force: :cascade

    execute "SET session_replication_role = 'origin';"

    # Recreate all tables with UUID primary keys

    # Enums as tables - Rails doesn't have built-in enum type
    create_table :subscription_plans, id: :uuid do |t|
      t.string :name, null: false, index: { unique: true }
    end

    create_table :transaction_task_statuses, id: :uuid do |t|
      t.string :name, null: false, index: { unique: true }
    end

    create_table :transaction_task_types, id: :uuid do |t|
      t.string :name, null: false, index: { unique: true }
    end

    create_table :listing_types, id: :uuid do |t|
      t.string :name, null: false, index: { unique: true }
    end

    create_table :purchase_and_sale_agreement_types, id: :uuid do |t|
      t.string :name, null: false, index: { unique: true }
    end

    create_table :transaction_categories, id: :uuid do |t|
      t.string :name, null: false, index: { unique: true }
    end

    # Users table
    create_table :users, id: :uuid do |t|
      t.string :email, null: false, index: { unique: true }
      t.string :encrypted_password, null: false
      t.boolean :onboarding_completed, null: false, default: false
      t.boolean :started_onboarding, null: false, default: false
      t.string :last_name, null: false
      t.string :name, null: false
      t.string :nickname, null: false
      t.string :picture, null: false
      t.references :subscription_plan, null: false, foreign_key: true, type: :uuid
      t.string :stripe_customer_id, index: { unique: true }
      t.string :reset_password_token, index: { unique: true }
      t.datetime :reset_password_sent_at
      t.datetime :remember_created_at
      t.integer :sign_in_count, default: 0, null: false
      t.datetime :current_sign_in_at
      t.datetime :last_sign_in_at
      t.string :current_sign_in_ip
      t.string :last_sign_in_ip

      t.timestamps
    end

    # User emails table
    create_table :user_emails, id: :uuid do |t|
      t.references :user, null: false, foreign_key: true, type: :uuid
      t.string :email, null: false, index: { unique: true }
      t.boolean :verified, null: false, default: false

      t.timestamps
    end

    # Clients table
    create_table :clients, id: :uuid do |t|
      t.string :name, null: false
      t.string :address, null: false
      t.string :city, null: false
      t.string :email, null: false, index: { unique: true }
      t.string :phone, null: false
      t.string :state, null: false
      t.string :zip_code, null: false

      t.timestamps
    end

    # Tasks table
    create_table :tasks, id: :uuid do |t|
      t.string :name, null: false
      t.text :description, null: false
      t.text :information, null: false
      t.string :link
      t.integer :due_date
      t.string :due_date_string
      t.integer :transaction_task_type, default: 0, null: false

      t.timestamps
    end

    # Tasks to listing types join table
    create_table :tasks_listing_types, id: false do |t|
      t.references :task, null: false, foreign_key: true, type: :uuid
      t.references :listing_type, null: false, foreign_key: true, type: :uuid

      t.index [ :task_id, :listing_type_id ], unique: true
    end

    # Transactions table
    create_table :transactions, id: :uuid do |t|
      t.float :amount, null: false
      t.text :description, null: false
      t.datetime :date, null: false
      t.string :address, null: false
      t.string :agent_email
      t.string :agent_name
      t.boolean :agent_paid
      t.string :agent_phone
      t.string :broker_mint_email
      t.string :buyer_comm
      t.string :city_state
      t.datetime :close_date
      t.float :closing_costs
      t.float :earnest_money
      t.string :escrow_address
      t.string :escrow_officer
      t.string :extension
      t.string :fb
      t.string :ig
      t.text :items_that_stay
      t.string :lender
      t.float :list_sale_percent
      t.string :listing_comm
      t.float :listing_price
      t.string :nwmls_number
      t.string :parcel_number
      t.datetime :pend_date
      t.boolean :referral
      t.boolean :status_changed_nwmls
      t.string :title_co
      t.string :title_number
      t.string :title_officer
      t.references :transaction_category, null: false, foreign_key: true, type: :uuid
      t.references :listing_type, foreign_key: true, type: :uuid
      t.datetime :age
      t.references :user, null: false, foreign_key: true, type: :uuid
      t.json :buyers_and_sellers
      t.text :representing, array: true, default: []
      t.boolean :is_active, null: false, default: true
      t.datetime :archived_at
      t.datetime :deleted_at
      t.boolean :deleted, null: false, default: false
      t.integer :psa_type

      t.timestamps
    end

    # Transaction tasks table
    create_table :transaction_tasks, id: :uuid do |t|
      t.datetime :due_date, null: false
      t.boolean :completed, null: false, default: false
      t.references :transaction, null: false, foreign_key: true, type: :uuid
      t.text :description
      t.text :information
      t.string :name
      t.references :task, foreign_key: true, type: :uuid
      t.integer :transaction_task_type, default: 0, null: false
      t.integer :status, default: 1, null: false

      t.timestamps
    end

    # Tasks to transactions join table
    create_table :tasks_transactions, id: false do |t|
      t.references :task, null: false, foreign_key: true, type: :uuid
      t.references :transaction, null: false, foreign_key: true, type: :uuid

      t.index [ :task_id, :transaction_id ], unique: true
    end

    # Teams table
    create_table :teams, id: :uuid do |t|
      t.string :name

      t.timestamps
    end

    # Team users table
    create_table :team_users, id: :uuid do |t|
      t.references :user, null: false, foreign_key: true, type: :uuid
      t.references :team, null: false, foreign_key: true, type: :uuid
      t.integer :role, null: false, default: 0

      t.timestamps
    end

    # JWT denylist table
    create_table :jwt_denylists, id: :uuid do |t|
      t.string :jti
      t.datetime :exp

      t.timestamps
    end
    add_index :jwt_denylists, :jti

    # Seed the enum values
    reversible do |dir|
      dir.up do
        execute <<-SQL
          INSERT INTO subscription_plans (id, name) VALUES
          ('11111111-1111-1111-1111-111111111111', 'FREE'),
          ('22222222-2222-2222-2222-222222222222', 'PREMIUM_MONTHLY'),
          ('33333333-3333-3333-3333-333333333333', 'PREMIUM_YEARLY');

          INSERT INTO transaction_task_statuses (id, name) VALUES
          ('11111111-1111-1111-1111-111111111111', 'PAST_DUE'),
          ('22222222-2222-2222-2222-222222222222', 'ON_TRACK'),
          ('33333333-3333-3333-3333-333333333333', 'COMING_UP');

          INSERT INTO transaction_task_types (id, name) VALUES
          ('11111111-1111-1111-1111-111111111111', 'TASK'),
          ('22222222-2222-2222-2222-222222222222', 'FORM');

          INSERT INTO listing_types (id, name) VALUES
          ('11111111-1111-1111-1111-111111111111', 'RESIDENTIAL'),
          ('22222222-2222-2222-2222-222222222222', 'VACANT_LAND'),
          ('33333333-3333-3333-3333-333333333333', 'MANUFACTURED_HOME_LEASED_LAND'),
          ('44444444-4444-4444-4444-444444444444', 'CONDOMINIUM');

          INSERT INTO purchase_and_sale_agreement_types (id, name) VALUES
          ('11111111-1111-1111-1111-111111111111', 'RESIDENTIAL'),
          ('22222222-2222-2222-2222-222222222222', 'VACANT_LAND'),
          ('33333333-3333-3333-3333-333333333333', 'MANUFACTURED_HOME_LEASED_LAND'),
          ('44444444-4444-4444-4444-444444444444', 'CONDOMINIUM');

          INSERT INTO transaction_categories (id, name) VALUES
          ('11111111-1111-1111-1111-111111111111', 'PSA'),
          ('22222222-2222-2222-2222-222222222222', 'LISTING');
        SQL
      end
    end
  end
end
