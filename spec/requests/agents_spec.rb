require 'rails_helper'

RSpec.describe 'Agents API', type: :request do
  path '/agents' do
    get('List current user agent profile') do
      tags 'Agents'
      security [ { bearerAuth: [] } ]
      produces 'application/json'
      response(200, 'successful') do
        schema type: :object,
               properties: {
                 agent: {
                   type: :object,
                   properties: {
                     id: { type: :string },
                     agent_name: { type: :string },
                     brokerage_name: { type: :string, nullable: true },
                     phone: { type: :string, nullable: true },
                     email: { type: :string, nullable: true },
                     license: { type: :string, nullable: true }
                   }
                 }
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

    post('Create agent profile') do
      tags 'Agents'
      security [ { bearerAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'

      parameter name: :agent_payload, in: :body, schema: {
        type: :object,
        properties: {
          agent: {
            type: :object,
            properties: {
              agent_name: { type: :string },
              brokerage_name: { type: :string },
              phone: { type: :string },
              email: { type: :string },
              license: { type: :string }
            },
            required: [ 'agent_name' ]
          }
        },
        required: [ 'agent' ]
      }

      response(201, 'created') do
        let(:agent_payload) { { agent: { agent_name: 'John Doe' } } }
        schema type: :object,
               properties: {
                 message: { type: :string },
                 agent: { type: :object }
               }
        run_test!
      end

      response(422, 'unprocessable entity') do
        let(:agent_payload) { { agent: {} } }
        schema '$ref' => '#/components/schemas/ErrorResponse'
        run_test!
      end
    end
  end

  path '/agents/{id}' do
    parameter name: :id, in: :path, type: :string

    put('Update agent profile') do
      tags 'Agents'
      security [ { bearerAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'

      parameter name: :agent_payload, in: :body, schema: {
        type: :object,
        properties: {
          agent: {
            type: :object,
            properties: {
              agent_name: { type: :string },
              brokerage_name: { type: :string },
              phone: { type: :string },
              email: { type: :string },
              license: { type: :string }
            }
          }
        },
        required: [ 'agent' ]
      }

      response(200, 'successful') do
        let(:id) { create(:agent, user: create(:user, user_type: 'agent')).id }
        let(:agent_payload) { { agent: { agent_name: 'Updated Name' } } }
        schema type: :object,
               properties: {
                 message: { type: :string },
                 agent: { type: :object }
               }
        run_test!
      end
    end

    delete('Delete agent profile') do
      tags 'Agents'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'successful') do
        let(:id) { create(:agent, user: create(:user, user_type: 'agent')).id }
        schema type: :object,
               properties: {
                 message: { type: :string }
               }
        run_test!
      end
    end
  end
end
