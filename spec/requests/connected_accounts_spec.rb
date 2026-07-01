require 'rails_helper'

RSpec.describe 'Connected Accounts API', type: :request do
  path '/users/{user_id}/connected_accounts' do
    parameter name: :user_id, in: :path, type: :string

    get('List connected accounts for user') do
      tags 'Connected Accounts'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'successful') do
        schema type: :array,
               items: {
                 type: :object,
                 properties: {
                   id: { type: :string },
                   provider: { type: :string },
                   uid: { type: :string, nullable: true },
                   selected_calendar_id: { type: :string, nullable: true },
                   selected_calendar_name: { type: :string, nullable: true },
                   created_at: { type: :string, format: :date_time },
                   updated_at: { type: :string, format: :date_time }
                 }
               }
        run_test!
      end

      response(401, 'unauthorized') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        run_test!
      end
    end
  end

  path '/connected_accounts/{id}' do
    parameter name: :id, in: :path, type: :string

    get('Show connected account') do
      tags 'Connected Accounts'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'successful') do
        schema type: :object,
               properties: {
                 id: { type: :string },
                 provider: { type: :string },
                 uid: { type: :string, nullable: true },
                 auth_data: { type: :object, additionalProperties: true },
                 selected_calendar_id: { type: :string, nullable: true },
                 selected_calendar_name: { type: :string, nullable: true }
               }
        run_test!
      end

      response(403, 'forbidden') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        run_test!
      end

      response(404, 'not found') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        run_test!
      end
    end
  end
end
