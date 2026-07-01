class CreateInitialSchema < ActiveRecord::Migration[8.0]
  def change
    # Enums as tables - Rails doesn't have built-in enum type
    create_table :subscription_plans do |t|
      t.string :name, null: false, index: { unique: true }
    end

    create_table :transaction_task_statuses do |t|
      t.string :name, null: false, index: { unique: true }
    end

    create_table :transaction_task_types do |t|
      t.string :name, null: false, index: { unique: true }
    end

    create_table :listing_types do |t|
      t.string :name, null: false, index: { unique: true }
    end

    create_table :purchase_and_sale_agreement_types do |t|
      t.string :name, null: false, index: { unique: true }
    end

    create_table :transaction_categories do |t|
      t.string :name, null: false, index: { unique: true }
    end

    # Users table
    create_table :users do |t|
      t.string :email, null: false, index: { unique: true }
      t.string :password_digest, null: false
      t.boolean :onboarding_completed, null: false, default: false
      t.boolean :started_onboarding, null: false, default: false
      t.string :last_name, null: false
      t.string :name, null: false
      t.string :nickname, null: false
      t.string :picture, null: false
      t.references :subscription_plan, null: false, foreign_key: true, default: 1 # Default to FREE
      t.string :stripe_customer_id, index: { unique: true }

      t.timestamps
    end

    # User emails table
    create_table :user_emails do |t|
      t.references :user, null: false, foreign_key: true
      t.string :email, null: false, index: { unique: true }
      t.boolean :verified, null: false, default: false

      t.timestamps
    end

    # Clients table
    create_table :clients do |t|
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
    create_table :tasks do |t|
      t.string :name, null: false
      t.text :description, null: false
      t.text :information, null: false
      t.string :link
      t.integer :due_date
      t.references :transaction_task_type, null: false, foreign_key: true
      t.string :due_date_string

      t.timestamps
    end

    # Tasks to listing types join table
    create_table :tasks_listing_types, id: false do |t|
      t.references :task, null: false, foreign_key: true
      t.references :listing_type, null: false, foreign_key: true

      t.index [ :task_id, :listing_type_id ], unique: true
    end

    # Tasks to PSA types join table
    create_table :tasks_purchase_and_sale_agreement_types, id: false do |t|
      t.references :task, null: false, foreign_key: true, index: { name: 'index_tasks_psa_types_on_task_id' }
      t.references :purchase_and_sale_agreement_type, null: false, foreign_key: true,
                  index: { name: 'index_tasks_psa_types_on_psa_type_id' }

      t.index [ :task_id, :purchase_and_sale_agreement_type_id ],
             unique: true,
             name: 'index_tasks_psa_types_unique'
    end

    # Transactions table
    create_table :transactions do |t|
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
      t.references :transaction_category, null: false, foreign_key: true
      t.references :listing_type, foreign_key: true
      t.references :purchase_and_sale_agreement_type, foreign_key: true
      t.datetime :age
      t.references :user, null: false, foreign_key: true
      t.json :buyers_and_sellers
      t.text :representing, array: true, default: []
      t.boolean :is_active, null: false, default: true
      t.datetime :archived_at
      t.datetime :deleted_at
      t.boolean :deleted, null: false, default: false

      t.timestamps
    end

    # Transaction tasks table
    create_table :transaction_tasks do |t|
      t.datetime :due_date, null: false
      t.boolean :completed, null: false, default: false
      t.references :transaction, null: false, foreign_key: true
      t.references :transaction_task_status, null: false, foreign_key: true, default: 2 # Default to ON_TRACK
      t.references :transaction_task_type, null: false, foreign_key: true, default: 2 # Default to FORM
      t.text :description
      t.text :information
      t.string :name
      t.references :task, foreign_key: true

      t.timestamps
    end

    # Tasks to transactions join table
    create_table :tasks_transactions, id: false do |t|
      t.references :task, null: false, foreign_key: true
      t.references :transaction, null: false, foreign_key: true

      t.index [ :task_id, :transaction_id ], unique: true
    end

    # Seed the enum values
    reversible do |dir|
      dir.up do
        execute <<-SQL
          INSERT INTO subscription_plans (id, name) VALUES
          (1, 'FREE'),
          (2, 'PREMIUM_MONTHLY'),
          (3, 'PREMIUM_YEARLY');

          INSERT INTO transaction_task_statuses (id, name) VALUES
          (1, 'PAST_DUE'),
          (2, 'ON_TRACK'),
          (3, 'COMING_UP');

          INSERT INTO transaction_task_types (id, name) VALUES
          (1, 'TASK'),
          (2, 'FORM');

          INSERT INTO listing_types (id, name) VALUES
          (1, 'RESIDENTIAL'),
          (2, 'VACANT_LAND'),
          (3, 'MANUFACTURED_HOME_LEASED_LAND'),
          (4, 'CONDOMINIUM');

          INSERT INTO purchase_and_sale_agreement_types (id, name) VALUES
          (1, 'RESIDENTIAL'),
          (2, 'VACANT_LAND'),
          (3, 'MANUFACTURED_HOME_LEASED_LAND'),
          (4, 'CONDOMINIUM');

          INSERT INTO transaction_categories (id, name) VALUES
          (1, 'PSA'),
          (2, 'LISTING');
        SQL
      end
    end
  end
end
