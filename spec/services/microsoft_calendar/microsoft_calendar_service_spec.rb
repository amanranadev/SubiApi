require 'rails_helper'

RSpec.describe MicrosoftCalendar::MicrosoftCalendarService do
  let(:user) { create(:user) }
  let(:connected_account) do
    create(:connected_account, :microsoft, :with_selected_calendar, user: user)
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

  subject { described_class.new(connected_account) }

  describe '#list_calendars' do
    context 'when successful' do
      before do
        stub_request(:get, "https://graph.microsoft.com/v1.0/me/calendars")
          .with(headers: { 'Authorization' => "Bearer #{connected_account.auth_data['token']}" })
          .to_return(
            status: 200,
            body: {
              value: [
                {
                  id: 'calendar1',
                  name: 'Calendar 1',
                  isDefaultCalendar: true,
                  canEdit: true
                },
                {
                  id: 'calendar2',
                  name: 'Calendar 2',
                  isDefaultCalendar: false,
                  canEdit: true
                }
              ]
            }.to_json,
            headers: { 'Content-Type' => 'application/json' }
          )
      end

      it 'returns a list of calendars' do
        result = subject.list_calendars

        expect(result).to be_an(Array)
        expect(result.length).to eq(2)
        expect(result.first[:id]).to eq('calendar1')
        expect(result.first[:name]).to eq('Calendar 1')
        expect(result.first[:is_primary]).to eq(true)
        expect(result.first[:can_write]).to eq(true)
      end
    end

    context 'when authorization fails' do
      before do
        stub_request(:get, "https://graph.microsoft.com/v1.0/me/calendars")
          .with(headers: { 'Authorization' => "Bearer #{connected_account.auth_data['token']}" })
          .to_return(status: 401, body: { error: { message: 'Unauthorized' } }.to_json)
      end

      it 'returns nil and logs the error' do
        expect(Rails.logger).to receive(:error).with(/Authorization error/)

        result = subject.list_calendars
        expect(result).to be_nil
      end
    end

    context 'when API returns an error' do
      before do
        stub_request(:get, "https://graph.microsoft.com/v1.0/me/calendars")
          .with(headers: { 'Authorization' => "Bearer #{connected_account.auth_data['token']}" })
          .to_return(status: 500, body: { error: { message: 'Server error' } }.to_json)
      end

      it 'returns an empty array and logs the error' do
        expect(Rails.logger).to receive(:error).with(/Microsoft Graph API error/)

        result = subject.list_calendars
        expect(result).to eq([])
      end
    end
  end

  describe '#create_calendar' do
    let(:calendar_name) { 'New Calendar' }

    context 'when successful' do
      before do
        stub_request(:post, "https://graph.microsoft.com/v1.0/me/calendars")
          .with(
            headers: {
              'Authorization' => "Bearer #{connected_account.auth_data['token']}",
              'Content-Type' => 'application/json'
            },
            body: { name: calendar_name }.to_json
          )
          .to_return(
            status: 201,
            body: {
              id: 'new_calendar_id',
              name: calendar_name,
              isDefaultCalendar: false
            }.to_json,
            headers: { 'Content-Type' => 'application/json' }
          )
      end

      it 'creates a new calendar' do
        result = subject.create_calendar(calendar_name)

        expect(result).to be_a(Hash)
        expect(result[:id]).to eq('new_calendar_id')
        expect(result[:name]).to eq(calendar_name)
        expect(result[:is_primary]).to eq(false)
      end
    end

    context 'when API returns an error' do
      before do
        stub_request(:post, "https://graph.microsoft.com/v1.0/me/calendars")
          .to_return(status: 400, body: { error: { message: 'Bad request' } }.to_json)
      end

      it 'returns nil and logs the error' do
        expect(Rails.logger).to receive(:error).with(/Failed to create calendar/)

        result = subject.create_calendar(calendar_name)
        expect(result).to be_nil
      end
    end
  end

  describe '#create_event_for_account' do
    let(:event_id) { 'event_id_123' }

    context 'when successful' do
      before do
        stub_request(:post, "https://graph.microsoft.com/v1.0/me/calendars/#{connected_account.selected_calendar_id}/events")
          .with(
            headers: {
              'Authorization' => "Bearer #{connected_account.auth_data['token']}",
              'Content-Type' => 'application/json'
            }
          )
          .to_return(
            status: 201,
            body: { id: event_id }.to_json,
            headers: { 'Content-Type' => 'application/json' }
          )
      end

      it 'creates a calendar event for a transaction task' do
        result = subject.create_event_for_account(transaction_task, connected_account)

        expect(result).to be_a(Hash)
        expect(result['id']).to eq(event_id)

        # Check that a ConnectedAccountCalendarEvent was created
        calendar_event = transaction_task.connected_account_calendar_events.last
        expect(calendar_event).not_to be_nil
        expect(calendar_event.external_event_id).to eq(event_id)
        expect(calendar_event.external_calendar_id).to eq(connected_account.selected_calendar_id)
        expect(calendar_event.connected_account).to eq(connected_account)
      end
    end

    context 'when the transaction task has no due date' do
      let(:task_without_due_date) do
        task = build(:transaction_task, parent_transaction: transaction)
        allow(task).to receive(:due_date).and_return(nil)
        task
      end

      it 'returns nil' do
        result = subject.create_event_for_account(task_without_due_date, connected_account)
        expect(result).to be_nil
      end
    end

    context 'when the connected account has no selected calendar' do
      let(:account_without_calendar) do
        create(:connected_account, :microsoft, user: user, selected_calendar_id: nil)
      end

      it 'returns nil' do
        result = subject.create_event_for_account(transaction_task, account_without_calendar)
        expect(result).to be_nil
      end
    end

    context 'when API returns an error' do
      before do
        stub_request(:post, "https://graph.microsoft.com/v1.0/me/calendars/#{connected_account.selected_calendar_id}/events")
          .to_return(status: 400, body: { error: { message: 'Bad request' } }.to_json)
      end

      it 'returns nil and logs the error' do
        expect(Rails.logger).to receive(:error).with(/Failed to create event/)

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
        external_calendar_id: connected_account.selected_calendar_id
      )
    end

    context 'when successful' do
      before do
        stub_request(:patch, "https://graph.microsoft.com/v1.0/me/calendars/#{calendar_event.external_calendar_id}/events/#{calendar_event.external_event_id}")
          .with(
            headers: {
              'Authorization' => "Bearer #{connected_account.auth_data['token']}",
              'Content-Type' => 'application/json'
            }
          )
          .to_return(
            status: 200,
            body: { id: calendar_event.external_event_id }.to_json,
            headers: { 'Content-Type' => 'application/json' }
          )
      end

      it 'updates a calendar event' do
        result = subject.update_event_for_account(transaction_task, calendar_event)

        expect(result).to be_a(Hash)
        expect(result['id']).to eq(calendar_event.external_event_id)
      end
    end

    context 'when the transaction task has no due date' do
      let(:task_without_due_date) do
        task = build(:transaction_task, parent_transaction: transaction)
        allow(task).to receive(:due_date).and_return(nil)
        task
      end

      it 'returns nil' do
        result = subject.update_event_for_account(task_without_due_date, calendar_event)
        expect(result).to be_nil
      end
    end

    context 'when API returns an error' do
      before do
        stub_request(:patch, "https://graph.microsoft.com/v1.0/me/calendars/#{calendar_event.external_calendar_id}/events/#{calendar_event.external_event_id}")
          .to_return(status: 404, body: { error: { message: 'Not found' } }.to_json)
      end

      it 'returns nil and logs the error' do
        expect(Rails.logger).to receive(:error).with(/Failed to update event/)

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
        external_calendar_id: connected_account.selected_calendar_id
      )
    end

    context 'when successful' do
      before do
        stub_request(:delete, "https://graph.microsoft.com/v1.0/me/calendars/#{calendar_event.external_calendar_id}/events/#{calendar_event.external_event_id}")
          .with(headers: { 'Authorization' => "Bearer #{connected_account.auth_data['token']}" })
          .to_return(status: 204)
      end

      it 'deletes a calendar event' do
        expect {
          result = subject.delete_event_for_account(transaction_task, calendar_event)
          expect(result).to eq(true)
        }.to change(ConnectedAccountCalendarEvent, :count).by(-1)
      end
    end

    context 'when the event is already deleted' do
      before do
        stub_request(:delete, "https://graph.microsoft.com/v1.0/me/calendars/#{calendar_event.external_calendar_id}/events/#{calendar_event.external_event_id}")
          .with(headers: { 'Authorization' => "Bearer #{connected_account.auth_data['token']}" })
          .to_return(status: 404)
      end

      it 'still returns true and destroys the record' do
        expect {
          result = subject.delete_event_for_account(transaction_task, calendar_event)
          expect(result).to eq(true)
        }.to change(ConnectedAccountCalendarEvent, :count).by(-1)
      end
    end

    context 'when the calendar event has no external_event_id' do
      let(:invalid_event) do
        event = build(:connected_account_calendar_event, connected_account: connected_account)
        allow(event).to receive(:external_event_id).and_return(nil)
        allow(event).to receive(:external_event_id?).and_return(false)
        allow(event).to receive(:present?).and_return(false)
        event
      end

      it 'returns false' do
        result = subject.delete_event_for_account(transaction_task, invalid_event)
        expect(result).to eq(false)
      end
    end

    context 'when API returns an error' do
      before do
        stub_request(:delete, "https://graph.microsoft.com/v1.0/me/calendars/#{calendar_event.external_calendar_id}/events/#{calendar_event.external_event_id}")
          .to_return(status: 500, body: { error: { message: 'Server error' } }.to_json)
      end

      it 'returns false and logs the error' do
        expect(Rails.logger).to receive(:error).with(/Failed to delete event/)

        expect {
          result = subject.delete_event_for_account(transaction_task, calendar_event)
          expect(result).to eq(false)
        }.not_to change(ConnectedAccountCalendarEvent, :count)
      end
    end
  end
end
