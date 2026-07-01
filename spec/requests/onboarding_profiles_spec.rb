require 'rails_helper'

RSpec.describe 'Onboarding Profiles API', type: :request do
  path '/onboarding_profiles' do
    get('Get onboarding profiles') do
      tags 'Onboarding Profiles'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'successful') do
        schema type: :object,
               properties: {
                 data: {
                   type: :object,
                   properties: {
                     agent: { type: :object, nullable: true },
                     transaction_coordinator: { type: :object, nullable: true }
                   }
                 },
                 user_type: { type: :string }
               }
        run_test!
      end

      response(401, 'unauthorized') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        run_test!
      end
    end

    post('Create onboarding profiles') do
      tags 'Onboarding Profiles'
      security [ { bearerAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'

      parameter name: :profile_payload, in: :body, schema: {
        type: :object,
        properties: {
          agent: { type: :object },
          transaction_coordinator: { type: :object }
        }
      }

      response(201, 'created') do
        let(:profile_payload) { { agent: { agent_name: 'John Doe' } } }
        schema type: :object,
               properties: {
                 message: { type: :string },
                 data: { type: :object }
               }
        run_test!
      end

      response(422, 'unprocessable entity') do
        let(:profile_payload) { {} }
        schema '$ref' => '#/components/schemas/ValidationErrorResponse'
        run_test!
      end
    end

    put('Update onboarding profiles') do
      tags 'Onboarding Profiles'
      security [ { bearerAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'

      parameter name: :profile_payload, in: :body, schema: {
        type: :object,
        properties: {
          agent: { type: :object },
          transaction_coordinator: { type: :object }
        }
      }

      response(200, 'successful') do
        let(:profile_payload) { { agent: { agent_name: 'Updated Name' } } }
        schema type: :object,
               properties: {
                 message: { type: :string },
                 data: { type: :object }
               }
        run_test!
      end
    end
  end
end
