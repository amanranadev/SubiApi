require 'rails_helper'

RSpec.describe TransactionTask, type: :model do
  describe 'associations' do
    it { should belong_to(:parent_transaction).class_name('Transaction').with_foreign_key('transaction_id') }
    it { should belong_to(:task).optional }
    it { should have_many(:connected_account_calendar_events).dependent(:destroy) }
  end

  describe 'validations' do
    it { should validate_presence_of(:due_date) }
  end

  describe 'enums' do
    it { should define_enum_for(:transaction_task_type).with_values(TASK: 0, FORM: 1) }
    it { should define_enum_for(:status).with_values(PAST_DUE: 0, ON_TRACK: 1, COMING_UP: 2, COMPLETED: 3) }
  end

  describe 'scopes' do
    let!(:completed_task) { create(:transaction_task, completed: true) }
    let!(:incomplete_task) { create(:transaction_task, completed: false) }
    let!(:past_due_task) { create(:transaction_task, :past_due) }
    let!(:on_track_task) { create(:transaction_task, :on_track) }
    let!(:coming_up_task) { create(:transaction_task, :coming_up) }

    it 'returns completed tasks' do
      expect(TransactionTask.completed).to include(completed_task)
      expect(TransactionTask.completed).not_to include(incomplete_task)
    end

    it 'returns incomplete tasks' do
      expect(TransactionTask.incomplete).to include(incomplete_task)
      expect(TransactionTask.incomplete).not_to include(completed_task)
    end

    it 'returns past due tasks' do
      expect(TransactionTask.past_due).to include(past_due_task)
      expect(TransactionTask.past_due).not_to include(on_track_task)
      expect(TransactionTask.past_due).not_to include(coming_up_task)
    end

    it 'returns on track tasks' do
      expect(TransactionTask.on_track).to include(on_track_task)
      expect(TransactionTask.on_track).not_to include(past_due_task)
      expect(TransactionTask.on_track).not_to include(coming_up_task)
    end

    it 'returns coming up tasks' do
      expect(TransactionTask.coming_up).to include(coming_up_task)
      expect(TransactionTask.coming_up).not_to include(past_due_task)
      expect(TransactionTask.coming_up).not_to include(on_track_task)
    end
  end

  describe 'callbacks' do
    let(:user) { create(:user) }
    let(:connected_account) { create(:connected_account, user: user, provider: 'google_oauth2') }
    let(:transaction) { create(:transaction, user: user) }

    context 'when conditions for syncing are met' do
      it 'enqueues GoogleCalendarSyncJob after commit' do
        # Ensure the user has a connected Google account
        connected_account

        # Create a transaction task that will trigger sync
        transaction_task = build(:transaction_task, parent_transaction: transaction)

        # Expect the job to be enqueued
        expect {
          transaction_task.save
        }.to have_enqueued_job(GoogleCalendarSyncJob).with(transaction_task.id)
      end

      it 'enqueues MicrosoftCalendarSyncJob when user has Microsoft account' do
        # Create a Microsoft connected account instead of Google
        create(:connected_account, user: user, provider: 'microsoft_graph')

        # Create a transaction task that will trigger sync
        transaction_task = build(:transaction_task, parent_transaction: transaction)

        # Expect the Microsoft job to be enqueued
        expect {
          transaction_task.save
        }.to have_enqueued_job(MicrosoftCalendarSyncJob).with(transaction_task.id)
      end

      it 'enqueues both calendar sync jobs when user has both providers' do
        # Create both Google and Microsoft connected accounts
        create(:connected_account, user: user, provider: 'google_oauth2')
        create(:connected_account, user: user, provider: 'microsoft_graph')

        # Create a transaction task that will trigger sync
        transaction_task = build(:transaction_task, parent_transaction: transaction)

        # Expect both jobs to be enqueued
        expect {
          transaction_task.save
        }.to have_enqueued_job(GoogleCalendarSyncJob).with(transaction_task.id)
          .and have_enqueued_job(MicrosoftCalendarSyncJob).with(transaction_task.id)
      end
    end

    context 'when conditions for syncing are not met' do
      it 'does not enqueue sync job when only non-syncable attributes are changed' do
        connected_account
        transaction_task = create(:transaction_task, parent_transaction: transaction)

        # Clear any jobs enqueued from the initial save
        clear_enqueued_jobs

        # Update only the status (which doesn't trigger sync)
        expect {
          transaction_task.update(status: :COMING_UP)
        }.not_to have_enqueued_job(GoogleCalendarSyncJob)
      end

      it 'does not enqueue sync job when user has no connected accounts' do
        # Create a user without any connected accounts
        user_without_accounts = create(:user)
        transaction_without_accounts = create(:transaction, user: user_without_accounts)
        transaction_task = build(:transaction_task, parent_transaction: transaction_without_accounts)

        expect {
          transaction_task.save
        }.not_to have_enqueued_job(GoogleCalendarSyncJob)
      end

      it 'does not enqueue sync job when user has no Google connected account' do
        user_without_google = create(:user)
        transaction_without_google = create(:transaction, user: user_without_google)
        transaction_task = build(:transaction_task, parent_transaction: transaction_without_google)

        expect {
          transaction_task.save
        }.not_to have_enqueued_job(GoogleCalendarSyncJob)
      end
    end
  end

  describe 'factory' do
    it 'has a valid factory' do
      expect(build(:transaction_task)).to be_valid
    end
  end
end
