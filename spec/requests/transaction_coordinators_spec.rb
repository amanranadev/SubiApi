require 'rails_helper'

RSpec.describe 'Transaction Coordinators API', type: :request do
  path '/transaction_coordinators' do
    get('List current user transaction coordinator profile') do
      tags 'Transaction Coordinators'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'successful') do
        schema type: :object,
               properties: {
                 transaction_coordinator: { type: :object }
               }
        run_test!
      end

      response(401, 'unauthorized') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        run_test!
      end

      response(404, 'not found') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        run_test!
      end
    end

    post('Create transaction coordinator profile') do
      tags 'Transaction Coordinators'
      security [ { bearerAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'

      parameter name: :tc_payload, in: :body, schema: {
        type: :object,
        properties: {
          transaction_coordinator: {
            type: :object,
            properties: {
              company_name: { type: :string },
              name_of_individual: { type: :string },
              phone: { type: :string },
              email: { type: :string },
              license: { type: :string }
            },
            required: [ 'company_name' ]
          }
        },
        required: [ 'transaction_coordinator' ]
      }

      response(201, 'created') do
        let(:tc_payload) { { transaction_coordinator: { company_name: 'TC Services LLC' } } }
        schema type: :object,
               properties: {
                 message: { type: :string },
                 transaction_coordinator: { type: :object }
               }
        run_test!
      end

      response(422, 'unprocessable entity') do
        let(:tc_payload) { { transaction_coordinator: {} } }
        schema '$ref' => '#/components/schemas/ErrorResponse'
        run_test!
      end
    end
  end

  path '/transaction_coordinators/{id}' do
    parameter name: :id, in: :path, type: :string

    put('Update transaction coordinator profile') do
      tags 'Transaction Coordinators'
      security [ { bearerAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'

      parameter name: :tc_payload, in: :body, schema: {
        type: :object,
        properties: {
          transaction_coordinator: {
            type: :object,
            properties: {
              company_name: { type: :string },
              name_of_individual: { type: :string },
              phone: { type: :string },
              email: { type: :string },
              license: { type: :string }
            }
          }
        },
        required: [ 'transaction_coordinator' ]
      }

      response(200, 'successful') do
        let(:id) { create(:transaction_coordinator, user: create(:user, user_type: 'transaction_coordinator')).id }
        let(:tc_payload) { { transaction_coordinator: { company_name: 'Updated Company' } } }
        schema type: :object,
               properties: {
                 message: { type: :string },
                 transaction_coordinator: { type: :object }
               }
        run_test!
      end
    end

    delete('Delete transaction coordinator profile') do
      tags 'Transaction Coordinators'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'successful') do
        let(:id) { create(:transaction_coordinator, user: create(:user, user_type: 'transaction_coordinator')).id }
        schema type: :object,
               properties: {
                 message: { type: :string }
               }
        run_test!
      end
    end
  end
end
