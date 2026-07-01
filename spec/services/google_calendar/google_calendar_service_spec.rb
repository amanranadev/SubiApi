require 'rails_helper'

RSpec.describe GoogleCalendar::GoogleCalendarService do
  let(:user) { create(:user) }
  let(:connected_account) do
    create(:connected_account,
      user: user,
      provider: 'google_oauth2',
      auth_data: {
        'token' => 'valid_token',
        'refresh_token' => 'refresh_token',
        'expires_at' => (Time.now + 1.day).to_i * 1000
      },
      selected_calendar_id: 'primary'
    )
  end

  let(:transaction) { create(:transaction, user: user) }
  let(:transaction_task) do
    create(:transaction_task,
      parent_transaction: transaction,
      name: 'Test Task',
      description: 'Test Description',
      due_date: Date.today + 1.day
    )
  end

  let(:calendar_service_double) { instance_double(Google::Apis::CalendarV3::CalendarService) }

  subject { described_class.new(connected_account) }

  before do
    # Mock the Google Calendar API service
    allow(Google::Apis::CalendarV3::CalendarService).to receive(:new).and_return(calendar_service_double)
    allow(calendar_service_double).to receive(:authorization=)
  end

  describe '#list_calendars' do
    let(:calendar_list) do
      calendar_items = [
        double(id: 'calendar1', summary: 'Calendar 1', description: 'Description 1', primary: true),
        double(id: 'calendar2', summary: 'Calendar 2', description: 'Description 2', primary: false)
      ]
      double(items: calendar_items)
    end

    before do
      allow(calendar_service_double).to receive(:list_calendar_lists).and_return(calendar_list)
    end

    it 'returns a list of calendars' do
      result = subject.list_calendars

      expect(result).to be_an(Array)
      expect(result.length).to eq(2)
      expect(result.first[:id]).to eq('calendar1')
      expect(result.first[:name]).to eq('Calendar 1')
      expect(result.first[:description]).to eq('Description 1')
      expect(result.first[:primary]).to eq(true)
    end

    context 'when an authorization error occurs' do
      before do
        allow(calendar_service_double).to receive(:list_calendar_lists)
          .and_raise(Google::Apis::AuthorizationError.new('Auth error'))
      end

      it 'returns nil and logs the error' do
        expect(Rails.logger).to receive(:error).with(/Authorization error/)

        result = subject.list_calendars
        expect(result).to eq(nil)
      end
    end

    context 'when a Signet authorization error occurs' do
      before do
        allow(calendar_service_double).to receive(:list_calendar_lists)
          .and_raise(Signet::AuthorizationError.new('Signet auth error'))
      end

      it 'returns nil and logs the error' do
        expect(Rails.logger).to receive(:error).with(/Authorization error/)

        result = subject.list_calendars
        expect(result).to eq(nil)
      end
    end

    context 'when a client error occurs' do
      before do
        allow(calendar_service_double).to receive(:list_calendar_lists)
          .and_raise(Google::Apis::ClientError.new('Client error'))
      end

      it 'returns an empty array and logs the error' do
        expect(Rails.logger).to receive(:error).with(/Google Calendar API error/)

        result = subject.list_calendars
        expect(result).to eq([])
      end
    end
  end

  describe '#create_calendar' do
    let(:new_calendar) do
      double(
        id: 'new_calendar_id',
        summary: 'New Calendar',
        description: 'Calendar created by OkSubi'
      )
    end

    before do
      allow(calendar_service_double).to receive(:insert_calendar).and_return(new_calendar)
    end

    it 'creates a new calendar' do
      result = subject.create_calendar('New Calendar')

      expect(result).to be_a(Hash)
      expect(result[:id]).to eq('new_calendar_id')
      expect(result[:name]).to eq('New Calendar')
      expect(result[:description]).to eq('Calendar created by OkSubi')
      expect(result[:primary]).to eq(false)
    end

    context 'when an authorization error occurs' do
      before do
        allow(calendar_service_double).to receive(:insert_calendar)
          .and_raise(Google::Apis::AuthorizationError.new('Auth error'))
      end

      it 'returns nil and logs the error' do
        expect(Rails.logger).to receive(:error).with(/Authorization error/)

        result = subject.create_calendar('New Calendar')
        expect(result).to be_nil
      end
    end
  end

  describe '#create_event_for_account' do
    let(:event_response) { double(id: 'event_id_123') }

    before do
      allow(calendar_service_double).to receive(:insert_event).and_return(event_response)
    end

    it 'creates a calendar event for a transaction task' do
      result = subject.create_event_for_account(transaction_task, connected_account)

      expect(result).to eq(event_response)

      # Check that a ConnectedAccountCalendarEvent was created
      calendar_event = transaction_task.connected_account_calendar_events.last
      expect(calendar_event).not_to be_nil
      expect(calendar_event.external_event_id).to eq('event_id_123')
      expect(calendar_event.external_calendar_id).to eq('primary')
      expect(calendar_event.connected_account).to eq(connected_account)
    end

    context 'when the transaction task has no due date' do
      it 'returns nil' do
        # Create a transaction task with a due date first (to satisfy validation)
        task = create(:transaction_task,
          parent_transaction: transaction,
          name: 'Test Task',
          description: 'Test Description'
        )

        # Then set the due_date to nil for the test
        allow(task).to receive(:due_date).and_return(nil)

        result = subject.create_event_for_account(task, connected_account)
        expect(result).to be_nil
      end
    end

    context 'when the connected account has no selected calendar' do
      let(:connected_account) do
        create(:connected_account,
          user: user,
          provider: 'google_oauth2',
          auth_data: {
            'token' => 'valid_token',
            'refresh_token' => 'refresh_token',
            'expires_at' => (Time.now + 1.day).to_i * 1000
          },
          selected_calendar_id: nil
        )
      end

      it 'returns nil' do
        result = subject.create_event_for_account(transaction_task, connected_account)
        expect(result).to be_nil
      end
    end

    context 'when an API error occurs' do
      before do
        allow(calendar_service_double).to receive(:insert_event)
          .and_raise(Google::Apis::ClientError.new('Client error'))
      end

      it 'returns nil and logs the error' do
        expect(Rails.logger).to receive(:error).with(/Google Calendar API error/)

        result = subject.create_event_for_account(transaction_task, connected_account)
        expect(result).to be_nil
      end
    end
  end

  describe '#update_event_for_account' do
    let(:calendar_event) do
      create(:connected_account_calendar_event,
        transaction_task: transaction_task,
        connected_account: connected_account,
        external_event_id: 'event_id_123',
        external_calendar_id: 'primary'
      )
    end

    let(:existing_event) { double }

    before do
      allow(calendar_service_double).to receive(:get_event).and_return(existing_event)
      allow(calendar_service_double).to receive(:update_event)
      allow(existing_event).to receive(:summary=)
      allow(existing_event).to receive(:description=)
      allow(existing_event).to receive(:start=)
      allow(existing_event).to receive(:end=)
    end

    it 'updates a calendar event' do
      result = subject.update_event_for_account(transaction_task, calendar_event)

      expect(calendar_service_double).to have_received(:get_event).with('primary', 'event_id_123')
      expect(existing_event).to have_received(:summary=).with('Test Task')
      expect(existing_event).to have_received(:description=).with(/Test Description/)
      expect(existing_event).to have_received(:start=).with(hash_including(date: transaction_task.due_date.to_date.to_s))
      expect(existing_event).to have_received(:end=).with(hash_including(date: transaction_task.due_date.to_date.to_s))
      expect(calendar_service_double).to have_received(:update_event).with('primary', 'event_id_123', existing_event)
    end

    context 'when the transaction task has no due date' do
      it 'returns nil' do
        # Create a transaction task with a due date first (to satisfy validation)
        task = create(:transaction_task,
          parent_transaction: transaction,
          name: 'Test Task',
          description: 'Test Description'
        )

        # Then set the due_date to nil for the test
        allow(task).to receive(:due_date).and_return(nil)

        result = subject.update_event_for_account(task, calendar_event)
        expect(result).to be_nil
      end
    end

    context 'when an API error occurs' do
      before do
        allow(calendar_service_double).to receive(:get_event)
          .and_raise(Google::Apis::ClientError.new('Client error'))
      end

      it 'returns nil and logs the error' do
        expect(Rails.logger).to receive(:error).with(/Google Calendar API error/)

        result = subject.update_event_for_account(transaction_task, calendar_event)
        expect(result).to be_nil
      end
    end
  end

  describe '#delete_event_for_account' do
    let(:calendar_event) do
      create(:connected_account_calendar_event,
        transaction_task: transaction_task,
        connected_account: connected_account,
        external_event_id: 'event_id_123',
        external_calendar_id: 'primary'
      )
    end

    before do
      allow(calendar_service_double).to receive(:delete_event)
      # Spy on the destroy method to ensure it's called
      allow(calendar_event).to receive(:destroy).and_call_original
    end

    it 'deletes a calendar event' do
      expect {
        result = subject.delete_event_for_account(transaction_task, calendar_event)
        expect(result).to eq(true)
      }.to change(ConnectedAccountCalendarEvent, :count).by(-1)

      expect(calendar_service_double).to have_received(:delete_event).with('primary', 'event_id_123')
      expect(calendar_event).to have_received(:destroy)
    end

    context 'when the calendar event has no external_event_id' do
      it 'returns false' do
        # Create a new transaction task to avoid uniqueness validation issues
        new_transaction = create(:transaction, user: user)
        new_task = create(:transaction_task, parent_transaction: new_transaction)

        # Create a calendar event with an external_event_id first (to satisfy validation)
        event = create(:connected_account_calendar_event,
          transaction_task: new_task,
          connected_account: connected_account,
          external_event_id: 'some_id',
          external_calendar_id: 'primary'
        )

        # Then set the external_event_id to nil for the test
        allow(event).to receive(:external_event_id).and_return(nil)
        allow(event).to receive(:external_event_id?).and_return(false)
        allow(event).to receive(:present?).and_return(false)

        result = subject.delete_event_for_account(new_task, event)
        expect(result).to be false
      end
    end

    context 'when an API error occurs' do
      before do
        allow(calendar_service_double).to receive(:delete_event)
          .and_raise(Google::Apis::ClientError.new('Client error'))
        # Spy on the destroy method to ensure it's not called
        allow(calendar_event).to receive(:destroy).and_call_original
      end

      it 'returns false and logs the error' do
        # Allow multiple error log calls (inner rescue logs, then re-raises to outer rescue)
        allow(Rails.logger).to receive(:error)
        expect(Rails.logger).to receive(:error).with(/Google Calendar API error/)

        expect {
          result = subject.delete_event_for_account(transaction_task, calendar_event)
          expect(result).to be false
        }.not_to change(ConnectedAccountCalendarEvent, :count)

        expect(calendar_event).not_to have_received(:destroy)
      end
    end
  end
end
