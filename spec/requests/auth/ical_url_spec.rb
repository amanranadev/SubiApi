require 'rails_helper'

RSpec.describe 'Auth iCal URL', type: :request do
  path '/auth/ical_url' do
    get('Get iCal URL') do
      tags 'Authentication'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'successful') do
        schema type: :object,
               properties: {
                 ical_url: { type: :string, format: :uri }
               },
               required: [ 'ical_url' ]
        run_test!
      end

      response(401, 'unauthorized') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        run_test!
      end
    end
  end
end
