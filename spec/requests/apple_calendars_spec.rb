require 'rails_helper'

RSpec.describe 'Apple Calendars API', type: :request do
  path '/apple_calendars' do
    get('List Apple calendars') do
      tags 'Apple Calendars'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'successful') do
        schema type: :object,
               properties: {
                 accounts: {
                   type: :array,
                   items: {
                     type: :object,
                     properties: {
                       id: { type: :string },
                       username: { type: :string },
                       name: { type: :string, nullable: true },
                       calendars: { type: :array, items: { type: :object } },
                       selected_calendar_id: { type: :string, nullable: true },
                       selected_calendar_name: { type: :string, nullable: true },
                       needs_consent: { type: :boolean }
                     }
                   }
                 },
                 calendars: { type: :array, items: { type: :object } },
                 selected_calendar_id: { type: :string, nullable: true },
                 selected_calendar_name: { type: :string, nullable: true }
               }
        run_test!
      end

      response(401, 'unauthorized') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        run_test!
      end
    end

    post('Create Apple calendar') do
      tags 'Apple Calendars'
      security [ { bearerAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'

      parameter name: :calendar_payload, in: :body, schema: {
        type: :object,
        properties: {
          name: { type: :string },
          description: { type: :string },
          account_id: { type: :string }
        },
        required: [ 'name' ]
      }

      response(200, 'successful') do
        let(:calendar_payload) { { name: 'New Calendar' } }
        schema type: :object,
               properties: {
                 id: { type: :string },
                 name: { type: :string },
                 description: { type: :string, nullable: true },
                 primary: { type: :boolean, nullable: true }
               }
        run_test!
      end

      response(400, 'bad request') do
        let(:calendar_payload) { { description: 'No name' } }
        schema '$ref' => '#/components/schemas/ErrorResponse'
        run_test!
      end

      response(422, 'unprocessable entity') do
        let(:calendar_payload) { { name: 'New Calendar' } }
        schema '$ref' => '#/components/schemas/ErrorResponse'
        run_test!
      end
    end
  end

  path '/apple_calendars/connect' do
    post('Connect Apple calendar account') do
      tags 'Apple Calendars'
      security [ { bearerAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'

      parameter name: :connect_payload, in: :body, schema: {
        type: :object,
        properties: {
          username: { type: :string },
          app_password: { type: :string },
          name: { type: :string }
        },
        required: [ 'username', 'app_password' ]
      }

      response(200, 'successful') do
        let(:connect_payload) { { username: 'test@icloud.com', app_password: 'app-specific-password' } }
        schema type: :object,
               properties: {
                 id: { type: :string },
                 username: { type: :string },
                 name: { type: :string, nullable: true },
                 message: { type: :string }
               }
        run_test!
      end

      response(400, 'bad request') do
        let(:connect_payload) { { username: 'test@icloud.com' } }
        schema '$ref' => '#/components/schemas/ErrorResponse'
        run_test!
      end

      response(401, 'unauthorized') do
        let(:connect_payload) { { username: 'test@icloud.com', app_password: 'wrong' } }
        schema '$ref' => '#/components/schemas/ErrorResponse'
        run_test!
      end
    end
  end

  path '/apple_calendars/check_access' do
    get('Check Apple calendar access') do
      tags 'Apple Calendars'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'successful') do
        schema type: :object,
               properties: {
                 accounts: {
                   type: :array,
                   items: {
                     type: :object,
                     properties: {
                       id: { type: :string },
                       username: { type: :string },
                       name: { type: :string, nullable: true },
                       needs_consent: { type: :boolean },
                       requires_reconnection: { type: :boolean, nullable: true }
                     }
                   }
                 }
               }
        run_test!
      end
    end
  end

  path '/apple_calendars/select' do
    put('Select Apple calendar') do
      tags 'Apple Calendars'
      security [ { bearerAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'

      parameter name: :select_payload, in: :body, schema: {
        type: :object,
        properties: {
          account_id: { type: :string },
          calendar_id: { type: :string },
          calendar_name: { type: :string }
        },
        required: [ 'account_id', 'calendar_id', 'calendar_name' ]
      }

      response(200, 'successful') do
        let(:select_payload) { { account_id: '1', calendar_id: 'cal_1', calendar_name: 'Home' } }
        schema type: :object,
               properties: {
                 account_id: { type: :string },
                 selected_calendar_id: { type: :string },
                 selected_calendar_name: { type: :string },
                 sync_initiated: { type: :boolean }
               }
        run_test!
      end

      response(400, 'bad request') do
        let(:select_payload) { { account_id: '1' } }
        schema '$ref' => '#/components/schemas/ErrorResponse'
        run_test!
      end

      response(422, 'unprocessable entity') do
        let(:select_payload) { { account_id: '1', calendar_id: 'cal_1', calendar_name: 'Home' } }
        schema '$ref' => '#/components/schemas/ErrorResponse'
        run_test!
      end
    end
  end
end
