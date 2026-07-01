class TransactionTaskComment < ApplicationRecord
  belongs_to :transaction_task
  belongs_to :user

  validates :content, presence: true
end
