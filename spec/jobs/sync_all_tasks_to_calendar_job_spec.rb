require 'rails_helper'

RSpec.describe SyncAllTasksToCalendarJob, type: :job do
  include ActiveSupport::Testing::TimeHelpers

  # Freeze time before let! blocks are evaluated to ensure Date.current is consistent
  around do |example|
    travel_to Time.zone.parse('2024-01-15 12:00:00') do
      example.run
    end
  end

  let(:user) { create(:user) }
  let(:connected_account) { create(:connected_account, :microsoft, :with_selected_calendar, user: user) }
  let(:transaction) { create(:transaction, user: user) }

  let!(:future_incomplete_task) do
    create(:transaction_task,
      parent_transaction: transaction,
      due_date: Date.current + 1.day,
      completed: false
    )
  end

  let!(:future_complete_task) do
    create(:transaction_task,
      parent_transaction: transaction,
      due_date: Date.current + 2.days,
      completed: true
    )
  end

  let!(:past_task) do
    create(:transaction_task,
      parent_transaction: transaction,
      due_date: Date.current - 1.day,
      completed: false
    )
  end

  let!(:today_task) do
    create(:transaction_task,
      parent_transaction: transaction,
      due_date: Date.current,
      completed: false
    )
  end

  before do
    allow(JobNotificationService).to receive(:broadcast_job_started)
    allow(JobNotificationService).to receive(:broadcast_job_completed)
    allow(JobNotificationService).to receive(:broadcast_job_failed)
  end

  describe '#perform' do
    context 'when user not found' do
      it 'returns early without processing' do
        expect(GoogleCalendarSyncJob).not_to receive(:perform_now)
        expect(MicrosoftCalendarSyncJob).not_to receive(:perform_now)

        described_class.new.perform('invalid_user_id', connected_account.id)
      end
    end

    context 'when connected account not found' do
      it 'returns early without processing' do
        expect(GoogleCalendarSyncJob).not_to receive(:perform_now)
        expect(MicrosoftCalendarSyncJob).not_to receive(:perform_now)

        described_class.new.perform(user.id, 'invalid_account_id')
      end
    end

    context 'when connected account has no selected calendar' do
      before do
        connected_account.update(selected_calendar_id: nil)
      end

      it 'returns early without processing' do
        expect(GoogleCalendarSyncJob).not_to receive(:perform_now)
        expect(MicrosoftCalendarSyncJob).not_to receive(:perform_now)

        described_class.new.perform(user.id, connected_account.id)
      end
    end

    context 'when all conditions are met' do
      context 'with Microsoft account' do
        it 'syncs only future incomplete tasks' do
          expect(MicrosoftCalendarSyncJob).to receive(:perform_now).with(future_incomplete_task.id)
          expect(MicrosoftCalendarSyncJob).to receive(:perform_now).with(today_task.id)
          expect(MicrosoftCalendarSyncJob).not_to receive(:perform_now).with(future_complete_task.id)
          expect(MicrosoftCalendarSyncJob).not_to receive(:perform_now).with(past_task.id)

          described_class.new.perform(user.id, connected_account.id)
        end

        it 'broadcasts job notifications' do
          allow(MicrosoftCalendarSyncJob).to receive(:perform_now)

          expect(JobNotificationService)
            .to receive(:broadcast_job_started)
            .with('SyncAllTasksToCalendarJob', anything, user.id, { connected_account_id: connected_account.id })

          expect(JobNotificationService)
            .to receive(:broadcast_job_completed)
            .with('SyncAllTasksToCalendarJob', anything, user.id,
              {
                connected_account_id: connected_account.id,
                tasks_synced: 2,
                total_tasks: 2
              })

          described_class.new.perform(user.id, connected_account.id)
        end

        it 'logs the sync count' do
          allow(MicrosoftCalendarSyncJob).to receive(:perform_now)

          expect(Rails.logger).to receive(:info).with(/Syncing 2 future tasks to microsoft_graph calendar/)

          described_class.new.perform(user.id, connected_account.id)
        end
      end

      context 'with Google account' do
        let(:google_account) { create(:connected_account, :with_selected_calendar, user: user, provider: 'google_oauth2') }

        it 'syncs using GoogleCalendarSyncJob' do
          expect(GoogleCalendarSyncJob).to receive(:perform_now).with(future_incomplete_task.id)
          expect(GoogleCalendarSyncJob).to receive(:perform_now).with(today_task.id)
          expect(MicrosoftCalendarSyncJob).not_to receive(:perform_now)

          described_class.new.perform(user.id, google_account.id)
        end
      end

      context 'when a task sync fails' do
        before do
          allow(MicrosoftCalendarSyncJob)
            .to receive(:perform_now)
            .with(future_incomplete_task.id)
            .and_raise(StandardError, 'Sync error')

          allow(MicrosoftCalendarSyncJob)
            .to receive(:perform_now)
            .with(today_task.id)
        end

        it 'continues syncing other tasks' do
          expect(Rails.logger).to receive(:error).with(/Error syncing task/)

          expect(MicrosoftCalendarSyncJob).to receive(:perform_now).with(today_task.id)

          described_class.new.perform(user.id, connected_account.id)
        end

        it 'reports the correct sync count' do
          allow(Rails.logger).to receive(:error)

          expect(JobNotificationService)
            .to receive(:broadcast_job_completed)
            .with('SyncAllTasksToCalendarJob', anything, user.id,
              {
                connected_account_id: connected_account.id,
                tasks_synced: 1,  # Only one succeeded
                total_tasks: 2
              })

          described_class.new.perform(user.id, connected_account.id)
        end
      end

      context 'with other users tasks' do
        let(:other_user) { create(:user) }
        let(:other_transaction) { create(:transaction, user: other_user) }
        let!(:other_user_task) do
          create(:transaction_task,
            parent_transaction: other_transaction,
            due_date: Date.current + 1.day,
            completed: false
          )
        end

        it 'does not sync other users tasks' do
          allow(MicrosoftCalendarSyncJob).to receive(:perform_now)

          expect(MicrosoftCalendarSyncJob).not_to receive(:perform_now).with(other_user_task.id)

          described_class.new.perform(user.id, connected_account.id)
        end
      end
    end

    context 'when an error occurs' do
      before do
        allow(TransactionTask).to receive(:joins).and_raise(StandardError, 'Database error')
      end

      it 'logs the error' do
        expect(Rails.logger).to receive(:error).with(/Error in SyncAllTasksToCalendarJob/)
        expect(Rails.logger).to receive(:error).with(anything)  # For the backtrace

        described_class.new.perform(user.id, connected_account.id)
      end

      it 'broadcasts job failed notification' do
        expect(JobNotificationService)
          .to receive(:broadcast_job_failed)
          .with('SyncAllTasksToCalendarJob', anything, user.id, 'Database error')

        described_class.new.perform(user.id, connected_account.id)
      end
    end
  end

  describe 'job configuration' do
    it 'uses the default queue' do
      expect(described_class.new.queue_name).to eq('default')
    end
  end
end
