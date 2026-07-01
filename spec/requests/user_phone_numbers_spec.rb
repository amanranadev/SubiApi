require 'rails_helper'

RSpec.describe 'User Phone Numbers API', type: :request do
  path '/users/{user_id}/phone_numbers' do
    parameter name: :user_id, in: :path, type: :string

    get('List user phone numbers') do
      tags 'User Phone Numbers'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'successful') do
        schema type: :object,
               properties: {
                 user_phone_numbers: {
                   type: :array,
                   items: { type: :object }
                 }
               }
        run_test!
      end
    end

    post('Create user phone number') do
      tags 'User Phone Numbers'
      security [ { bearerAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'

      parameter name: :phone_payload, in: :body, schema: {
        type: :object,
        properties: {
          phone_number: { type: :string }
        },
        required: [ 'phone_number' ]
      }

      response(201, 'created') do
        let(:phone_payload) { { phone_number: '555-123-4567' } }
        schema type: :object,
               properties: {
                 user_phone_number: { type: :object }
               }
        run_test!
      end

      response(422, 'unprocessable entity') do
        let(:phone_payload) { { phone_number: '' } }
        schema '$ref' => '#/components/schemas/ValidationErrorResponse'
        run_test!
      end
    end
  end

  path '/user-phone-numbers/{id}' do
    parameter name: :id, in: :path, type: :string

    get('Show user phone number') do
      tags 'User Phone Numbers'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'successful') do
        schema type: :object,
               properties: {
                 user_phone_number: { type: :object }
               }
        run_test!
      end

      response(404, 'not found') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        run_test!
      end
    end
  end

  path '/user_phone_numbers/{id}' do
    parameter name: :id, in: :path, type: :string

    delete('Delete user phone number') do
      tags 'User Phone Numbers'
      security [ { bearerAuth: [] } ]

      response(204, 'no content') do
        run_test!
      end

      response(404, 'not found') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        run_test!
      end
    end
  end
end
