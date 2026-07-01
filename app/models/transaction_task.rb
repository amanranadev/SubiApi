class TransactionTask < ApplicationRecord
  belongs_to :parent_transaction, class_name: "Transaction", foreign_key: "transaction_id"
  belongs_to :task, optional: true
  belongs_to :checklist_task, optional: true
  has_many :connected_account_calendar_events, dependent: :destroy
  has_many :comments, dependent: :destroy

  # Define the enum for transaction_task_type
  enum :transaction_task_type, { TASK: 0, FORM: 1 }

  # Define the enum for status
  enum :status, { PAST_DUE: 0, ON_TRACK: 1, COMING_UP: 2, COMPLETED: 3 }

  # Define the enum for priority
  enum :priority, { LOW: 0, MEDIUM: 1, HIGH: 2, URGENT: 3 }

  # Dynamic status calculation based on due date
  def calculated_status
    return nil unless due_date.present?
    return :COMPLETED if completed?

    days_until_due = (due_date.to_date - Date.current).to_i

    if days_until_due < 0
      :PAST_DUE
    elsif days_until_due <= 3
      :COMING_UP
    else
      :ON_TRACK
    end
  end

  # Update status based on due date before saving
  before_save :update_status_from_due_date

  private

  def update_status_from_due_date
    self.status = calculated_status if calculated_status.present?
  end

  validates :due_date, presence: true

  scope :completed, -> { where(completed: true) }
  scope :incomplete, -> { where(completed: false) }
  scope :past_due, -> { where(status: :PAST_DUE) }
  scope :on_track, -> { where(status: :ON_TRACK) }
  scope :coming_up, -> { where(status: :COMING_UP) }
  scope :from_checklist, -> { where.not(checklist_task_id: nil) }

  # Callbacks for calendar sync
  after_commit :sync_with_calendars, if: :should_sync_with_calendars?

  private

  # Determine if the task should be synced with calendars
  def should_sync_with_calendars?
    # Only sync if due_date, completed, or name changed
    (saved_change_to_due_date? || saved_change_to_completed? || saved_change_to_name? || saved_change_to_description?) &&
    # And the parent transaction has a user
    parent_transaction&.user.present? &&
    # And the user has at least one calendar connected account
    parent_transaction.user.connected_accounts.where(provider: [ "google_oauth2", "microsoft_graph" ]).exists?
  end

  # Sync the task with all calendar providers
  def sync_with_calendars
    user = parent_transaction.user

    # Use a cache key to prevent duplicate job enqueuing within a short time window
    # This prevents the after_commit callback from enqueuing the same job multiple times
    cache_key = "calendar_sync_job:#{id}"

    # Check if we've already enqueued a sync job for this task recently (within 5 seconds)
    if Rails.cache.exist?(cache_key)
      Rails.logger.debug "Skipping duplicate calendar sync job for task #{id}"
      return
    end

    # Set a cache key that expires in 5 seconds to prevent duplicates
    Rails.cache.write(cache_key, true, expires_in: 5.seconds)

    # Sync with Google Calendar if connected
    if user.connected_accounts.exists?(provider: "google_oauth2")
      GoogleCalendarSyncJob.perform_later(id)
    end

    # Sync with Microsoft Calendar if connected
    if user.connected_accounts.exists?(provider: "microsoft_graph")
      MicrosoftCalendarSyncJob.perform_later(id)
    end
  end
end
