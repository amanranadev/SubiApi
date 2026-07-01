require 'rails_helper'

RSpec.describe AppleCalendarSyncJob, type: :job do
  let(:user) { create(:user) }
  let(:transaction) { create(:transaction, user: user) }
  let(:transaction_task) do
    create(:transaction_task,
      parent_transaction: transaction,
      name: 'Test Task',
      description: 'Test Description',
      due_date: Date.today + 1.day,
      completed: false
    )
  end

  let(:connected_account) do
    create(:connected_account,
      user: user,
      provider: 'apple_calendar',
      auth_data: {
        'username' => 'test@icloud.com',
        'app_password' => 'encrypted_app_password',
        'name' => 'Test User'
      },
      selected_calendar_id: 'https://caldav.icloud.com/12345/calendars/home'
    )
  end

  let(:calendar_service_double) { instance_double(AppleCalendar::AppleCalendarService) }

  before do
    allow(AppleCalendar::AppleCalendarService).to receive(:new).and_return(calendar_service_double)
    allow(calendar_service_double).to receive(:create_event)
    allow(calendar_service_double).to receive(:update_event)
    allow(calendar_service_double).to receive(:delete_event)
  end

  describe '#perform' do
    context 'when task is not found' do
      it 'returns early without error' do
        expect { described_class.new.perform(99999) }.not_to raise_error
      end
    end

    context 'when user has no Apple calendar accounts' do
      it 'returns early without error' do
        expect { described_class.new.perform(transaction_task.id) }.not_to raise_error
        expect(calendar_service_double).not_to have_received(:create_event)
      end
    end

    context 'when user has Apple calendar accounts' do
      before do
        connected_account # Create the connected account
      end

      context 'when task is not completed' do
        context 'and no calendar event exists' do
          it 'creates a new calendar event' do
            described_class.new.perform(transaction_task.id)

            expect(calendar_service_double).to have_received(:create_event).with(transaction_task)
            expect(calendar_service_double).not_to have_received(:update_event)
            expect(calendar_service_double).not_to have_received(:delete_event)
          end
        end

        context 'and a calendar event already exists' do
          let!(:calendar_event) do
            create(:connected_account_calendar_event,
              transaction_task: transaction_task,
              connected_account: connected_account,
              external_event_id: 'https://caldav.icloud.com/events/event-123.ics',
              external_calendar_id: 'https://caldav.icloud.com/12345/calendars/home'
            )
          end

          it 'updates the existing calendar event' do
            described_class.new.perform(transaction_task.id)

            expect(calendar_service_double).to have_received(:update_event).with(transaction_task)
            expect(calendar_service_double).not_to have_received(:create_event)
            expect(calendar_service_double).not_to have_received(:delete_event)
          end
        end
      end

      context 'when task is completed' do
        before do
          transaction_task.update(completed: true)
        end

        it 'deletes the calendar event' do
          described_class.new.perform(transaction_task.id)

          expect(calendar_service_double).to have_received(:delete_event).with(transaction_task)
          expect(calendar_service_double).not_to have_received(:create_event)
          expect(calendar_service_double).not_to have_received(:update_event)
        end
      end

      context 'when connected account has no selected calendar' do
        before do
          connected_account.update(selected_calendar_id: nil)
        end

        it 'skips sync for that account' do
          described_class.new.perform(transaction_task.id)

          expect(calendar_service_double).not_to have_received(:create_event)
          expect(calendar_service_double).not_to have_received(:update_event)
          expect(calendar_service_double).not_to have_received(:delete_event)
        end
      end

      context 'when calendar service raises an error' do
        before do
          allow(calendar_service_double).to receive(:create_event)
            .and_raise(StandardError.new('CalDAV error'))
          allow(Rails.logger).to receive(:error)
        end

        it 'logs the error and continues' do
          expect { described_class.new.perform(transaction_task.id) }.not_to raise_error

          expect(Rails.logger).to have_received(:error).with(
            /Error syncing task #{transaction_task.id} to Apple calendar/
          )
        end
      end

      context 'with multiple Apple calendar accounts' do
        let!(:second_connected_account) do
          create(:connected_account,
            user: user,
            provider: 'apple_calendar',
            uid: 'second@icloud.com',
            auth_data: {
              'username' => 'second@icloud.com',
              'app_password' => 'encrypted_app_password_2',
              'name' => 'Second User'
            },
            selected_calendar_id: 'https://caldav.icloud.com/67890/calendars/work'
          )
        end

        let(:second_calendar_service_double) { instance_double(AppleCalendar::AppleCalendarService) }

        before do
          allow(AppleCalendar::AppleCalendarService).to receive(:new)
            .with(connected_account).and_return(calendar_service_double)
          allow(AppleCalendar::AppleCalendarService).to receive(:new)
            .with(second_connected_account).and_return(second_calendar_service_double)
          allow(second_calendar_service_double).to receive(:create_event)
        end

        it 'syncs to all connected Apple calendar accounts' do
          described_class.new.perform(transaction_task.id)

          expect(calendar_service_double).to have_received(:create_event).with(transaction_task)
          expect(second_calendar_service_double).to have_received(:create_event).with(transaction_task)
        end

        context 'when one account fails' do
          before do
            allow(calendar_service_double).to receive(:create_event)
              .and_raise(StandardError.new('First account error'))
            allow(Rails.logger).to receive(:error)
          end

          it 'continues with other accounts' do
            described_class.new.perform(transaction_task.id)

            expect(Rails.logger).to have_received(:error).with(
              /Error syncing task #{transaction_task.id} to Apple calendar \(account #{connected_account.id}\)/
            )
            expect(second_calendar_service_double).to have_received(:create_event).with(transaction_task)
          end
        end
      end
    end
  end
end
