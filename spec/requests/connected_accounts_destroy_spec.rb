require 'rails_helper'

RSpec.describe 'Connected Accounts Destroy API', type: :request do
  path '/connected_accounts/{id}' do
    parameter name: :id, in: :path, type: :string

    delete('Delete connected account') do
      tags 'Connected Accounts'
      security [ { bearerAuth: [] } ]

      response(204, 'no content') do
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
