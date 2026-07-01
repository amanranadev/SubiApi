require 'rails_helper'
require 'swagger_helper'

RSpec.describe 'Google Calendars', type: :request do
  let(:user) { create(:user) }
  let(:headers) { auth_headers(user)[0] }

  # Create a Google OAuth connected account for the user
  let!(:google_account) do
    create(:connected_account,
      user: user,
      provider: 'google_oauth2',
      uid: '123456789',
      auth_data: {
        'token' => 'mock_access_token',
        'refresh_token' => 'mock_refresh_token',
        'expires_at' => (1.hour.from_now.to_i * 1000), # Convert to milliseconds
        'email' => 'test@gmail.com',
        'name' => 'Test User',
        'last_name' => 'User',
        'nickname' => 'testuser'
      }
    )
  end

  # Mock Google Calendar API responses
  before do
    # Mock the Google Calendar service
    allow_any_instance_of(GoogleCalendar::GoogleCalendarService).to receive(:list_calendars).and_return([
      {
        id: 'primary',
        name: 'Primary Calendar',
        description: nil,
        primary: true
      },
      {
        id: 'secondary_calendar_id',
        name: 'Work Calendar',
        description: 'Work events',
        primary: false
      }
    ])

    allow_any_instance_of(GoogleCalendar::GoogleCalendarService).to receive(:create_calendar).and_return({
      id: 'new_calendar_id',
      name: 'SUBI Calendar',
      description: 'Calendar for SUBI tasks',
      primary: false
    })

    allow_any_instance_of(GoogleCalendar::GoogleCalendarService).to receive(:list_events).and_return([
      {
        id: 'event_1',
        summary: 'Event 1',
        description: 'Test event',
        start: Time.current.iso8601,
        end: 1.hour.from_now.iso8601,
        location: nil,
        status: 'confirmed'
      }
    ])

    allow_any_instance_of(GoogleCalendar::GoogleCalendarService).to receive(:delete_calendar_event).and_return(:deleted)
    allow_any_instance_of(GoogleCalendar::GoogleCalendarService).to receive(:update_calendar_event).and_return({
      status: :updated,
      event: {
        id: 'event_1',
        summary: 'Updated Event',
        description: 'Updated description',
        start: Time.current.iso8601,
        end: 1.hour.from_now.iso8601,
        location: nil,
        status: 'confirmed'
      }
    })
  end

  path '/google_calendars' do
    get('List Google Calendars') do
      tags 'Google Calendars'
      description 'Get all Google calendars for the authenticated user'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'successful') do
        schema '$ref' => '#/components/schemas/GoogleCalendarsIndexResponse'

        let(:Authorization) { headers['Authorization'] }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['accounts']).to be_an(Array)
          expect(data['accounts'].size).to eq(1)
          expect(data['calendars']).to be_an(Array)
          expect(data['calendars'].size).to eq(2)

          primary_calendar = data['calendars'].find { |cal| cal['primary'] }
          expect(primary_calendar).to be_present
          expect(primary_calendar['name']).to eq('Primary Calendar')
        end
      end

      response(400, 'bad request when no Google account connected') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:Authorization) { headers['Authorization'] }

        before do
          google_account.destroy
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['error']).to include('No Google account')
        end
      end

      response(401, 'unauthorized') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:Authorization) { 'Bearer invalid_token' }
        run_test!
      end
    end

    post('Create Google Calendar') do
      tags 'Google Calendars'
      description 'Create a new Google calendar'
      security [ { bearerAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'

      parameter name: :calendar_data, in: :body, schema: {
        '$ref' => '#/components/schemas/GoogleCalendarCreateRequest'
      }

      response(200, 'calendar created') do
        schema '$ref' => '#/components/schemas/GoogleCalendar'

        let(:Authorization) { headers['Authorization'] }
        let(:calendar_data) do
          {
            name: 'SUBI Calendar',
            description: 'Calendar for SUBI tasks'
          }
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to eq('new_calendar_id')
          expect(data['name']).to eq('SUBI Calendar')
        end
      end

      response(400, 'bad request') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:Authorization) { headers['Authorization'] }
        let(:calendar_data) { {} }
        run_test!
      end

      response(400, 'bad request when no Google account connected') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:Authorization) { headers['Authorization'] }
        let(:calendar_data) { { name: 'Test' } }

        before do
          google_account.destroy
        end

        run_test!
      end

      response(422, 'unprocessable entity') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:Authorization) { headers['Authorization'] }
        let(:calendar_data) { { name: 'Test' } }

        before do
          allow_any_instance_of(GoogleCalendar::GoogleCalendarService).to receive(:create_calendar).and_return(nil)
        end

        run_test!
      end
    end
  end

  path '/google_calendars/select' do
    put('Select Google Calendar') do
      tags 'Google Calendars'
      description 'Select a Google calendar for syncing tasks'
      security [ { bearerAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'

      parameter name: :selection_data, in: :body, schema: {
        '$ref' => '#/components/schemas/GoogleCalendarSelectRequest'
      }

      response(200, 'successful') do
        schema '$ref' => '#/components/schemas/GoogleCalendarSelectResponse'

        let(:Authorization) { headers['Authorization'] }
        let(:selection_data) { { account_id: google_account.id, calendar_id: 'primary', calendar_name: 'Primary Calendar' } }

        before do
          # Mock the background job
          allow(SyncAllTasksToCalendarJob).to receive(:perform_later)
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['account_id']).to eq(google_account.id)
          expect(data['selected_calendar_id']).to eq('primary')
          expect(data['selected_calendar_name']).to eq('Primary Calendar')
          expect(data['sync_initiated']).to be true

          # Verify the selection was saved
          google_account.reload
          expect(google_account.selected_calendar_id).to eq('primary')
        end
      end

      response(400, 'bad request') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:Authorization) { headers['Authorization'] }
        let(:selection_data) { {} }
        run_test!
      end

      response(400, 'bad request when no Google account connected') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:Authorization) { headers['Authorization'] }
        let(:selection_data) { { account_id: 999, calendar_id: 'primary', calendar_name: 'Primary' } }

        before do
          google_account.destroy
        end

        run_test!
      end

      response(422, 'unprocessable entity') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:Authorization) { headers['Authorization'] }
        let(:selection_data) { { account_id: google_account.id, calendar_id: 'primary', calendar_name: 'Primary Calendar' } }

        before do
          allow(SyncAllTasksToCalendarJob).to receive(:perform_later)
          allow_any_instance_of(ConnectedAccount).to receive(:update).and_return(false)
        end

        run_test!
      end
    end
  end

  path '/google_calendars/check_access' do
    get('Check Google Calendar Access') do
      tags 'Google Calendars'
      description 'Check if the user has valid Google Calendar access'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'access valid') do
        schema '$ref' => '#/components/schemas/GoogleCalendarCheckAccessResponse'

        let(:Authorization) { headers['Authorization'] }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['accounts']).to be_an(Array)
          expect(data['accounts'].size).to eq(1)
          expect(data['accounts'][0]['needs_consent']).to be false
        end
      end

      response(200, 'needs consent when no refresh token') do
        schema '$ref' => '#/components/schemas/GoogleCalendarCheckAccessResponse'

        let(:Authorization) { headers['Authorization'] }

        before do
          google_account.update(
            auth_data: google_account.auth_data.merge(
              'refresh_token' => nil
            )
          )
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['accounts'][0]['needs_consent']).to be true
          expect(data['accounts'][0]['consent_url']).to be_present
        end
      end

      response(400, 'no Google account connected') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:Authorization) { headers['Authorization'] }

        before do
          google_account.destroy
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['error']).to include('No Google account')
        end
      end
    end
  end

  path '/google_calendars/events' do
    get('List Google Calendar Events') do
      tags 'Google Calendars'
      description 'List events from the selected Google calendar(s) across connected accounts'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      parameter name: :time_min, in: :query, required: false, schema: { type: :string, format: 'date-time' }, description: 'Filter events starting at/after this time (ISO 8601)'
      parameter name: :time_max, in: :query, required: false, schema: { type: :string, format: 'date-time' }, description: 'Filter events ending at/before this time (ISO 8601)'
      parameter name: :max_results, in: :query, required: false, schema: { type: :integer, minimum: 1, maximum: 2500 }, description: 'Max events per calendar (capped by backend)'
      parameter name: :start_date, in: :query, required: false, schema: { type: :string, format: 'date' }, description: 'Legacy alias for time_min (YYYY-MM-DD)'
      parameter name: :end_date, in: :query, required: false, schema: { type: :string, format: 'date' }, description: 'Legacy alias for time_max (YYYY-MM-DD)'

      response(200, 'successful') do
        schema '$ref' => '#/components/schemas/GoogleCalendarEventsResponse'
        let(:Authorization) { headers['Authorization'] }

        before do
          google_account.update(selected_calendar_id: 'primary', selected_calendar_name: 'Primary Calendar')
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['events']).to be_an(Array)
        end
      end

      response(400, 'bad request when no Google account connected') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:Authorization) { headers['Authorization'] }

        before do
          google_account.destroy
        end

        run_test!
      end

      response(401, 'unauthorized') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:Authorization) { 'Bearer invalid_token' }
        run_test!
      end
    end

    post('Create Google Calendar Event') do
      tags 'Google Calendars'
      description 'Create a new event in the selected Google calendar'
      security [ { bearerAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'

      parameter name: :event_create, in: :body, schema: {
        '$ref' => '#/components/schemas/GoogleCalendarEventCreateRequest'
      }

      response(201, 'created') do
        schema '$ref' => '#/components/schemas/GoogleCalendarEventCreateResponse'
        let(:Authorization) { headers['Authorization'] }
        let(:event_create) do
          {
            summary: 'New Event',
            description: 'Created from API',
            start: Time.current.iso8601,
            end: 1.hour.from_now.iso8601
          }
        end

        before do
          google_account.update(selected_calendar_id: 'primary', selected_calendar_name: 'Primary Calendar')
          allow_any_instance_of(GoogleCalendar::GoogleCalendarService).to receive(:create_calendar_event).and_return({
            status: :created,
            event: {
              id: 'event_new',
              summary: 'New Event',
              description: 'Created from API',
              start: Time.current.iso8601,
              end: 1.hour.from_now.iso8601,
              location: nil,
              status: 'confirmed'
            }
          })
        end

        run_test!
      end

      response(400, 'bad request when no Google account connected') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:Authorization) { headers['Authorization'] }
        let(:event_create) { { summary: 'New Event', start: Time.current.iso8601, end: 1.hour.from_now.iso8601 } }

        before do
          google_account.destroy
        end

        run_test!
      end

      response(400, 'bad request') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:Authorization) { headers['Authorization'] }
        let(:event_create) { {} }

        before do
          google_account.update(selected_calendar_id: 'primary', selected_calendar_name: 'Primary Calendar')
        end

        run_test!
      end

      response(422, 'unprocessable entity') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:Authorization) { headers['Authorization'] }
        let(:event_create) { { summary: 'New Event', start: Time.current.iso8601, end: 1.hour.from_now.iso8601 } }

        before do
          google_account.update(selected_calendar_id: 'primary', selected_calendar_name: 'Primary Calendar')
          allow_any_instance_of(GoogleCalendar::GoogleCalendarService).to receive(:create_calendar_event).and_return(nil)
        end

        run_test!
      end

      response(401, 'unauthorized') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:Authorization) { 'Bearer invalid_token' }
        let(:event_create) { { summary: 'New Event', start: Time.current.iso8601, end: 1.hour.from_now.iso8601 } }
        run_test!
      end
    end
  end

  path '/google_calendars/events/{event_id}' do
    parameter name: :event_id, in: :path, type: :string, description: 'Google Calendar Event ID'

    delete('Delete Google Calendar Event') do
      tags 'Google Calendars'
      description 'Delete a specific event from the selected Google calendar'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'deleted') do
        schema '$ref' => '#/components/schemas/GoogleCalendarEventDeleteResponse'
        let(:Authorization) { headers['Authorization'] }
        let(:event_id) { 'event_1' }

        before do
          google_account.update(selected_calendar_id: 'primary', selected_calendar_name: 'Primary Calendar')
        end

        run_test!
      end

      response(400, 'bad request when no Google account connected') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:Authorization) { headers['Authorization'] }
        let(:event_id) { 'event_1' }

        before do
          google_account.destroy
        end

        run_test!
      end

      response(404, 'not found') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:Authorization) { headers['Authorization'] }
        let(:event_id) { 'missing_event' }

        before do
          google_account.update(selected_calendar_id: 'primary', selected_calendar_name: 'Primary Calendar')
          allow_any_instance_of(GoogleCalendar::GoogleCalendarService).to receive(:delete_calendar_event).and_return(:not_found)
        end

        run_test!
      end

      response(401, 'unauthorized') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:Authorization) { 'Bearer invalid_token' }
        let(:event_id) { 'event_1' }
        run_test!
      end
    end

    patch('Update Google Calendar Event') do
      tags 'Google Calendars'
      description 'Update a specific event in the selected Google calendar'
      security [ { bearerAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'

      parameter name: :event_update, in: :body, schema: {
        '$ref' => '#/components/schemas/GoogleCalendarEventUpdateRequest'
      }

      response(200, 'updated') do
        schema '$ref' => '#/components/schemas/GoogleCalendarEventUpdateResponse'
        let(:Authorization) { headers['Authorization'] }
        let(:event_id) { 'event_1' }
        let(:event_update) { { summary: 'Updated Event' } }

        before do
          google_account.update(selected_calendar_id: 'primary', selected_calendar_name: 'Primary Calendar')
        end

        run_test!
      end

      response(400, 'bad request') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:Authorization) { headers['Authorization'] }
        let(:event_id) { 'event_1' }
        let(:event_update) { {} }

        before do
          google_account.update(selected_calendar_id: 'primary', selected_calendar_name: 'Primary Calendar')
        end

        run_test!
      end

      response(404, 'not found') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:Authorization) { headers['Authorization'] }
        let(:event_id) { 'missing_event' }
        let(:event_update) { { summary: 'Updated Event' } }

        before do
          google_account.update(selected_calendar_id: 'primary', selected_calendar_name: 'Primary Calendar')
          allow_any_instance_of(GoogleCalendar::GoogleCalendarService).to receive(:update_calendar_event).and_return({ status: :not_found })
        end

        run_test!
      end

      response(422, 'unprocessable entity') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:Authorization) { headers['Authorization'] }
        let(:event_id) { 'event_1' }
        let(:event_update) { { summary: 'Updated Event' } }

        before do
          google_account.update(selected_calendar_id: 'primary', selected_calendar_name: 'Primary Calendar')
          allow_any_instance_of(GoogleCalendar::GoogleCalendarService).to receive(:update_calendar_event).and_return({ status: :error, message: 'API error' })
        end

        run_test!
      end

      response(401, 'unauthorized') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:Authorization) { 'Bearer invalid_token' }
        let(:event_id) { 'event_1' }
        let(:event_update) { { summary: 'Updated Event' } }
        run_test!
      end
    end
  end

  describe 'OAuth token refresh' do
    context 'when access token is expired' do
      before do
        google_account.update(
          auth_data: google_account.auth_data.merge(
            'expires_at' => (1.minute.ago.to_i * 1000) # Convert to milliseconds
          )
        )

        # Mock token refresh
        allow_any_instance_of(ConnectedAccount).to receive(:refresh_token_if_needed).and_return(true)
        allow_any_instance_of(ConnectedAccount).to receive(:valid_access_token).and_return('new_access_token')
      end

      it 'automatically refreshes the token before making API calls' do
        get '/google_calendars', headers: headers

        expect(response).to have_http_status(200)
        data = JSON.parse(response.body)
        expect(data['accounts']).to be_an(Array)
        expect(data['calendars']).to be_an(Array)
      end
    end
  end

  describe 'error handling' do
    context 'when Google API returns an error' do
      before do
        # The service should return nil on authorization errors
        allow_any_instance_of(GoogleCalendar::GoogleCalendarService).to receive(:list_calendars)
          .and_return(nil)
      end

      it 'returns needs consent response' do
        get '/google_calendars', headers: headers

        expect(response).to have_http_status(200)
        data = JSON.parse(response.body)
        # When authorization fails, the service returns nil for calendars
        # and the controller marks the account as needs_consent
        expect(data['accounts'][0]['needs_consent']).to be true
      end
    end

    context 'when Google API is unavailable' do
      before do
        # The service should return nil or empty array on server errors
        allow_any_instance_of(GoogleCalendar::GoogleCalendarService).to receive(:list_calendars)
          .and_return([])
      end

      it 'returns empty calendars array' do
        get '/google_calendars', headers: headers

        expect(response).to have_http_status(200)
        data = JSON.parse(response.body)
        # When there's a server error, the service returns empty array
        expect(data['accounts'][0]['calendars']).to eq([])
      end
    end
  end

  describe 'calendar selection persistence' do
    it 'remembers the selected calendar across requests' do
      # Select a calendar
      put '/google_calendars/select',
        params: {
          account_id: google_account.id,
          calendar_id: 'secondary_calendar_id',
          calendar_name: 'Work Calendar'
        },
        headers: headers
      expect(response).to have_http_status(200)

      # Get calendars and verify the selection is marked
      get '/google_calendars', headers: headers
      data = JSON.parse(response.body)

      expect(data['selected_calendar_id']).to eq('secondary_calendar_id')
      expect(data['accounts'][0]['selected_calendar_id']).to eq('secondary_calendar_id')
    end
  end
end
