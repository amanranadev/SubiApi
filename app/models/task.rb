class Task < ApplicationRecord
  # Define the enum for transaction_task_type
  enum :transaction_task_type, { TASK: 0, FORM: 1 }

  # Define the enum for listing_type
  enum :listing_type, {
    RESIDENTIAL: 0,
    VACANT_LAND: 1,
    MANUFACTURED_HOME_LEASED_LAND: 2,
    CONDOMINIUM: 3,
    MULTIFAMILY: 4,
    COMMERCIAL: 5
  }

  has_and_belongs_to_many :parent_transactions, class_name: "Transaction", join_table: "tasks_transactions"
  has_many :transaction_tasks

  validates :name, presence: true
end
