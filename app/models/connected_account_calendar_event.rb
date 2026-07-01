class ConnectedAccountCalendarEvent < ApplicationRecord
  belongs_to :transaction_task
  belongs_to :connected_account

  validates :external_event_id, presence: true
  validates :external_calendar_id, presence: true
  validates :connected_account_id, uniqueness: { scope: :transaction_task_id, case_sensitive: true }
end
