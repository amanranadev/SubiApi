require 'rails_helper'

RSpec.describe 'Microsoft Calendars API', type: :request do
  path '/microsoft_calendars' do
    get('List Microsoft calendars') do
      tags 'Microsoft Calendars'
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
                       email: { type: :string, nullable: true },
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

      response(400, 'bad request') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        run_test!
      end
    end

    post('Create Microsoft calendar') do
      tags 'Microsoft Calendars'
      security [ { bearerAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'

      parameter name: :calendar_payload, in: :body, schema: {
        type: :object,
        properties: {
          account_id: { type: :string },
          name: { type: :string },
          description: { type: :string }
        },
        required: [ 'name' ]
      }

      response(200, 'successful') do
        let(:calendar_payload) { { name: 'New Calendar' } }
        schema type: :object,
               properties: {
                 id: { type: :string },
                 name: { type: :string },
                 is_primary: { type: :boolean, nullable: true }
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

  path '/microsoft_calendars/check_access' do
    get('Check Microsoft calendar access') do
      tags 'Microsoft Calendars'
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
                       email: { type: :string, nullable: true },
                       name: { type: :string, nullable: true },
                       needs_consent: { type: :boolean },
                       consent_url: { type: :string, nullable: true }
                     }
                   }
                 }
               }
        run_test!
      end

      response(400, 'bad request') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        run_test!
      end
    end
  end

  path '/microsoft_calendars/select' do
    put('Select Microsoft calendar') do
      tags 'Microsoft Calendars'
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
        let(:select_payload) { { account_id: '1', calendar_id: 'cal_1', calendar_name: 'Primary' } }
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
        let(:select_payload) { { account_id: '1', calendar_id: 'cal_1', calendar_name: 'Primary' } }
        schema '$ref' => '#/components/schemas/ErrorResponse'
        run_test!
      end
    end
  end
end
