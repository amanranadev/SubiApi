require 'rails_helper'

RSpec.describe MicrosoftCalendarSyncJob, type: :job do
  let(:user) { create(:user) }
  let(:transaction) { create(:transaction, user: user) }
  let(:transaction_task) do
    create(:transaction_task,
      parent_transaction: transaction,
      due_date: Date.today + 1.day,
      completed: false
    )
  end
  let(:connected_account) do
    create(:connected_account, :microsoft, :with_selected_calendar, user: user)
  end
  let(:calendar_service) { instance_double(MicrosoftCalendar::MicrosoftCalendarService) }

  before do
    allow(JobNotificationService).to receive(:broadcast_job_started)
    allow(JobNotificationService).to receive(:broadcast_job_completed)
    allow(JobNotificationService).to receive(:broadcast_job_failed)
  end

  describe '#perform' do
    context 'when transaction task not found' do
      it 'returns early without processing' do
        expect(MicrosoftCalendar::MicrosoftCalendarService).not_to receive(:new)

        described_class.new.perform('invalid_id')
      end
    end

    context 'when transaction task exists' do
      context 'when user has no Microsoft accounts' do
        it 'returns early without processing' do
          # Don't create any connected accounts
          expect(MicrosoftCalendar::MicrosoftCalendarService).not_to receive(:new)

          described_class.new.perform(transaction_task.id)
        end
      end

      context 'when user has Microsoft accounts' do
        before do
          connected_account
          allow(MicrosoftCalendar::MicrosoftCalendarService)
            .to receive(:new).with(connected_account).and_return(calendar_service)
        end

        context 'when account has no selected calendar' do
          before do
            connected_account.update(selected_calendar_id: nil)
          end

          it 'skips the account' do
            expect(calendar_service).not_to receive(:create_event_for_account)
            expect(calendar_service).not_to receive(:update_event_for_account)
            expect(calendar_service).not_to receive(:delete_event_for_account)

            described_class.new.perform(transaction_task.id)
          end
        end

        context 'when task has due date and is not completed' do
          context 'when no existing calendar event' do
            it 'creates a new event' do
              expect(calendar_service)
                .to receive(:create_event_for_account)
                .with(transaction_task, connected_account)
                .and_return({ 'id' => 'new_event_id' })

              described_class.new.perform(transaction_task.id)
            end

            it 'broadcasts job notifications' do
              allow(calendar_service).to receive(:create_event_for_account)

              expect(JobNotificationService)
                .to receive(:broadcast_job_started)
                .with('MicrosoftCalendarSyncJob', anything, user.id, { transaction_task_id: transaction_task.id })

              expect(JobNotificationService)
                .to receive(:broadcast_job_completed)
                .with('MicrosoftCalendarSyncJob', anything, user.id, { transaction_task_id: transaction_task.id, status: 'synced' })

              described_class.new.perform(transaction_task.id)
            end
          end

          context 'when existing calendar event exists' do
            let!(:calendar_event) do
              create(:connected_account_calendar_event,
                transaction_task: transaction_task,
                connected_account: connected_account,
                external_event_id: 'existing_event_id',
                external_calendar_id: connected_account.selected_calendar_id
              )
            end

            it 'updates the existing event' do
              expect(calendar_service)
                .to receive(:update_event_for_account)
                .with(transaction_task, calendar_event)
                .and_return({ 'id' => 'existing_event_id' })

              expect(calendar_service).not_to receive(:create_event_for_account)

              described_class.new.perform(transaction_task.id)
            end
          end
        end

        context 'when task is completed' do
          before do
            transaction_task.update(completed: true)
          end

          context 'when calendar event exists' do
            let!(:calendar_event) do
              create(:connected_account_calendar_event,
                transaction_task: transaction_task,
                connected_account: connected_account,
                external_event_id: 'existing_event_id',
                external_calendar_id: connected_account.selected_calendar_id
              )
            end

            it 'deletes the calendar event' do
              expect(calendar_service)
                .to receive(:delete_event_for_account)
                .with(transaction_task, calendar_event)

              expect(calendar_service).not_to receive(:create_event_for_account)
              expect(calendar_service).not_to receive(:update_event_for_account)

              described_class.new.perform(transaction_task.id)
            end
          end

          context 'when no calendar event exists' do
            it 'does not attempt to delete' do
              expect(calendar_service).not_to receive(:delete_event_for_account)
              expect(calendar_service).not_to receive(:create_event_for_account)
              expect(calendar_service).not_to receive(:update_event_for_account)

              described_class.new.perform(transaction_task.id)
            end
          end
        end

        context 'when task has no due date' do
          let(:task_without_due_date) do
            task = create(:transaction_task,
              parent_transaction: transaction,
              due_date: Date.today,  # Required by validation
              completed: false
            )
            # Mock the due_date to return nil
            allow(task).to receive(:due_date).and_return(nil)
            task
          end

          context 'when calendar event exists' do
            let!(:calendar_event) do
              create(:connected_account_calendar_event,
                transaction_task: task_without_due_date,
                connected_account: connected_account,
                external_event_id: 'existing_event_id',
                external_calendar_id: connected_account.selected_calendar_id
              )
            end

            it 'deletes the calendar event' do
              # Need to set up the service for this specific task
              allow(MicrosoftCalendar::MicrosoftCalendarService)
                .to receive(:new).with(connected_account).and_return(calendar_service)

              # Since the task is fetched from DB, we need to mock it
              allow(TransactionTask).to receive(:find_by).with(id: task_without_due_date.id).and_return(task_without_due_date)

              expect(calendar_service)
                .to receive(:delete_event_for_account)
                .with(task_without_due_date, calendar_event)

              described_class.new.perform(task_without_due_date.id)
            end
          end
        end

        context 'when multiple Microsoft accounts exist' do
          let(:second_account) do
            create(:connected_account, :microsoft, :with_selected_calendar, user: user)
          end
          let(:second_service) { instance_double(MicrosoftCalendar::MicrosoftCalendarService) }

          before do
            second_account
            allow(MicrosoftCalendar::MicrosoftCalendarService)
              .to receive(:new).with(connected_account).and_return(calendar_service)
            allow(MicrosoftCalendar::MicrosoftCalendarService)
              .to receive(:new).with(second_account).and_return(second_service)
          end

          it 'syncs with all accounts' do
            expect(calendar_service)
              .to receive(:create_event_for_account)
              .with(transaction_task, connected_account)

            expect(second_service)
              .to receive(:create_event_for_account)
              .with(transaction_task, second_account)

            described_class.new.perform(transaction_task.id)
          end
        end

        context 'when an error occurs' do
          before do
            allow(calendar_service)
              .to receive(:create_event_for_account)
              .and_raise(StandardError, 'Test error')
          end

          it 'logs the error' do
            expect(Rails.logger).to receive(:error).with(/Error syncing transaction task/)
            expect(Rails.logger).to receive(:error).with(anything)

            described_class.new.perform(transaction_task.id)
          end

          it 'broadcasts job failed notification' do
            expect(JobNotificationService)
              .to receive(:broadcast_job_failed)
              .with('MicrosoftCalendarSyncJob', anything, user.id, 'Test error')

            described_class.new.perform(transaction_task.id)
          end
        end
      end
    end
  end

  describe 'job configuration' do
    it 'uses the default queue' do
      expect(described_class.new.queue_name).to eq('default')
    end
  end
end
