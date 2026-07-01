require 'rails_helper'

RSpec.describe 'Reports API', type: :request do
  path '/report/problem' do
    post('Report a problem') do
      tags 'Reports'
      security [ { bearerAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'

      parameter name: :report_payload, in: :body, schema: {
        type: :object,
        properties: {
          description: { type: :string },
          formData: { type: :object, additionalProperties: true },
          aiResult: { type: :object, additionalProperties: true },
          extractedText: { type: :object, additionalProperties: true }
        },
        required: [ 'description' ]
      }

      response(200, 'successful') do
        let(:report_payload) { { description: 'Test problem description' } }
        schema type: :object,
               properties: {
                 success: { type: :boolean },
                 message: { type: :string }
               },
               required: [ 'success', 'message' ]
        run_test!
      end

      response(401, 'unauthorized') do
        let(:report_payload) { { description: 'Test problem description' } }
        schema '$ref' => '#/components/schemas/ErrorResponse'
        run_test!
      end

      response(422, 'unprocessable entity') do
        let(:report_payload) { { formData: {} } }
        schema '$ref' => '#/components/schemas/ErrorResponse'
        run_test!
      end
    end
  end
end
