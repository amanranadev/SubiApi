require 'swagger_helper'

RSpec.describe 'iCal Feeds API', type: :request do
  path '/ical/{token}/tasks.ics' do
    get 'Get iCal feed' do
      tags 'iCal Feed'
      produces 'text/calendar'
      parameter name: :token, in: :path, type: :string, required: true,
                description: 'User\'s unique iCal token for authentication'

      response '200', 'Returns iCal feed with user tasks' do
        let(:user) { create(:user) }
        let(:transaction) { create(:transaction, user: user) }
        let!(:task) do
          create(:transaction_task,
            parent_transaction: transaction,
            name: 'Test Task',
            due_date: Date.current + 5.days
          )
        end
        let(:token) { user.ensure_ical_token; user.ical_token }

        schema type: :string,
               example: "BEGIN:VCALENDAR\nVERSION:2.0\nPRODID:-//SUBI//Tasks//EN\nBEGIN:VEVENT\n..."

        run_test! do |response|
          expect(response.headers['Content-Type']).to include('text/calendar')
          expect(response.headers['Content-Disposition']).to include('filename="subi-tasks.ics"')
          expect(response.body).to include('BEGIN:VCALENDAR')
          expect(response.body).to include('Test Task')
        end
      end

      response '401', 'Unauthorized - Invalid or missing token' do
        let(:token) { 'invalid_token' }

        schema type: :string, example: 'Invalid token'

        run_test!
      end
    end
  end
end
