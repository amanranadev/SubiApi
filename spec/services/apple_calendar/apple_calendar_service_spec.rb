require 'rails_helper'

RSpec.describe AppleCalendar::AppleCalendarService do
  let(:user) { create(:user) }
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

  let(:transaction) { create(:transaction, user: user) }
  let(:transaction_task) do
    create(:transaction_task,
      parent_transaction: transaction,
      name: 'Test Task',
      description: 'Test Description',
      due_date: Date.today + 1.day
    )
  end

  let(:calendav_client_double) { instance_double(Calendav::Client) }
  let(:calendars_double) { instance_double(Calendav::Clients::CalendarsClient) }
  let(:events_double) { instance_double(Calendav::Clients::EventsClient) }

  subject { described_class.new(connected_account) }

  before do
    # Mock Calendav gem
    allow(Calendav).to receive(:credentials).and_return(double)
    allow(Calendav).to receive(:client).and_return(calendav_client_double)
    allow(calendav_client_double).to receive(:calendars).and_return(calendars_double)
    allow(calendav_client_double).to receive(:events).and_return(events_double)
  end

  describe '#list_calendars' do
    let(:calendar_list) do
      [
        instance_double(Calendav::Calendar, url: 'https://caldav.icloud.com/12345/calendars/home', display_name: 'Home', description: 'Home Calendar'),
        instance_double(Calendav::Calendar, url: 'https://caldav.icloud.com/12345/calendars/work', display_name: 'Work', description: 'Work Calendar')
      ]
    end

    before do
      allow(calendars_double).to receive(:list).and_return(calendar_list)
    end

    it 'returns a list of calendars' do
      result = subject.list_calendars

      expect(result).to be_an(Array)
      expect(result.length).to eq(2)
      expect(result.first[:id]).to eq('https://caldav.icloud.com/12345/calendars/home')
      expect(result.first[:name]).to eq('Home')
      expect(result.first[:description]).to eq('Home Calendar')
      expect(result.first[:primary]).to be_truthy # Home calendar is considered primary
    end

    context 'when an authorization error occurs' do
      before do
        allow(calendars_double).to receive(:list)
          .and_raise(StandardError.new('401 Unauthorized'))
      end

      it 'returns nil and logs the error' do
        expect(Rails.logger).to receive(:error).with(/Apple CalDAV authorization error/)

        result = subject.list_calendars
        expect(result).to eq(nil)
      end
    end

    context 'when a general error occurs' do
      before do
        allow(calendars_double).to receive(:list)
          .and_raise(StandardError.new('General error'))
      end

      it 'returns an empty array and logs the error' do
        expect(Rails.logger).to receive(:error).with(/Apple CalDAV API error/)

        result = subject.list_calendars
        expect(result).to eq([])
      end
    end
  end

  describe '#create_calendar' do
    let(:new_calendar_url) { 'https://caldav.icloud.com/12345/calendars/new-calendar' }

    before do
      allow(calendars_double).to receive(:create).and_return(new_calendar_url)
    end

    it 'creates a new calendar' do
      result = subject.create_calendar('New Calendar', 'New Description')

      expect(result).to be_a(Hash)
      expect(result[:id]).to eq(new_calendar_url)
      expect(result[:name]).to eq('New Calendar')
      expect(result[:description]).to eq('New Description')
      expect(result[:primary]).to eq(false)
    end

    context 'when an error occurs' do
      before do
        allow(calendars_double).to receive(:create)
          .and_raise(StandardError.new('CalDAV error'))
      end

      it 'returns nil and logs the error' do
        expect(Rails.logger).to receive(:error).with(/Apple CalDAV error creating calendar/)

        result = subject.create_calendar('New Calendar')
        expect(result).to be_nil
      end
    end
  end

  describe '#create_event_for_account' do
    let(:event_scaffold) { instance_double(Calendav::Event, url: 'https://caldav.icloud.com/events/event-123.ics') }

    before do
      allow(events_double).to receive(:create).and_return(event_scaffold)
    end

    it 'creates a calendar event for a transaction task' do
      result = subject.create_event_for_account(transaction_task, connected_account)

      expect(result).to eq(event_scaffold)

      # Check that a ConnectedAccountCalendarEvent was created
      calendar_event = transaction_task.connected_account_calendar_events.last
      expect(calendar_event).not_to be_nil
      expect(calendar_event.external_event_id).to eq('https://caldav.icloud.com/events/event-123.ics')
      expect(calendar_event.external_calendar_id).to eq('https://caldav.icloud.com/12345/calendars/home')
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
          provider: 'apple_calendar',
          auth_data: {
            'username' => 'test@icloud.com',
            'app_password' => 'encrypted_app_password',
            'name' => 'Test User'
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
        allow(events_double).to receive(:create)
          .and_raise(StandardError.new('CalDAV error'))
      end

      it 'returns nil and logs the error' do
        expect(Rails.logger).to receive(:error).with(/Apple CalDAV error creating event/)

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
        external_event_id: 'https://caldav.icloud.com/events/event-123.ics',
        external_calendar_id: 'https://caldav.icloud.com/12345/calendars/home'
      )
    end

    before do
      allow(events_double).to receive(:update)
    end

    it 'updates a calendar event' do
      result = subject.update_event_for_account(transaction_task, calendar_event)

      expect(events_double).to have_received(:update).with(
        'https://caldav.icloud.com/events/event-123.ics',
        anything # The iCal data
      )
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
        allow(events_double).to receive(:update)
          .and_raise(StandardError.new('CalDAV error'))
      end

      it 'returns nil and logs the error' do
        expect(Rails.logger).to receive(:error).with(/Apple CalDAV error updating event/)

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
        external_event_id: 'https://caldav.icloud.com/events/event-123.ics',
        external_calendar_id: 'https://caldav.icloud.com/12345/calendars/home'
      )
    end

    before do
      allow(events_double).to receive(:delete)
      # Spy on the destroy method to ensure it's called
      allow(calendar_event).to receive(:destroy).and_call_original
    end

    it 'deletes a calendar event' do
      expect {
        result = subject.delete_event_for_account(transaction_task, calendar_event)
        expect(result).to eq(true)
      }.to change(ConnectedAccountCalendarEvent, :count).by(-1)

      expect(events_double).to have_received(:delete).with('https://caldav.icloud.com/events/event-123.ics')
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
          external_calendar_id: 'https://caldav.icloud.com/12345/calendars/home'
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
        allow(events_double).to receive(:delete)
          .and_raise(StandardError.new('CalDAV error'))
        # Spy on the destroy method to ensure it's not called
        allow(calendar_event).to receive(:destroy).and_call_original
      end

      it 'returns nil and logs the error' do
        expect(Rails.logger).to receive(:error).with(/Apple CalDAV error deleting event/)

        expect {
          result = subject.delete_event_for_account(transaction_task, calendar_event)
          expect(result).to be_nil
        }.not_to change(ConnectedAccountCalendarEvent, :count)

        expect(calendar_event).not_to have_received(:destroy)
      end
    end
  end

  describe 'when CalDAV client cannot be created' do
    before do
      allow(Calendav).to receive(:client).and_return(nil)
    end

    it 'handles missing client gracefully' do
      expect(subject.list_calendars).to be_nil
      expect(subject.create_calendar('Test')).to be_nil
      expect(subject.create_event_for_account(transaction_task, connected_account)).to be_nil
    end
  end
end
