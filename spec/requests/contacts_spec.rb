require 'rails_helper'

RSpec.describe 'Contacts API', type: :request do
  path '/contacts' do
    get('List contacts') do
      tags 'Contacts'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      parameter name: :vendor_type, in: :query, type: :string, required: false
      parameter name: :favorites, in: :query, type: :string, required: false
      parameter name: :search, in: :query, type: :string, required: false

      response(200, 'successful') do
        schema type: :object,
               properties: {
                 contacts: {
                   type: :array,
                   items: { type: :object }
                 }
               }
        run_test!
      end
    end

    post('Create contact') do
      tags 'Contacts'
      security [ { bearerAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'

      parameter name: :contact_payload, in: :body, schema: {
        type: :object,
        properties: {
          contact: {
            type: :object,
            properties: {
              vendor_type: { type: :string },
              company_name: { type: :string },
              individual_name: { type: :string },
              phone_number: { type: :string },
              email: { type: :string },
              website: { type: :string },
              license: { type: :string },
              notes: { type: :string }
            },
            required: [ 'vendor_type' ]
          }
        },
        required: [ 'contact' ]
      }

      response(201, 'created') do
        let(:contact_payload) { { contact: { vendor_type: 'Electrician' } } }
        schema type: :object,
               properties: {
                 contact: { type: :object }
               }
        run_test!
      end

      response(422, 'unprocessable entity') do
        let(:contact_payload) { { contact: { vendor_type: '' } } }
        schema '$ref' => '#/components/schemas/ValidationErrorResponse'
        run_test!
      end
    end
  end

  path '/contacts/{id}' do
    parameter name: :id, in: :path, type: :string

    get('Show contact') do
      tags 'Contacts'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'successful') do
        schema type: :object
        run_test!
      end

      response(404, 'not found') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        run_test!
      end
    end

    put('Update contact') do
      tags 'Contacts'
      security [ { bearerAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'

      parameter name: :contact_payload, in: :body, schema: {
        type: :object,
        properties: {
          contact: {
            type: :object,
            properties: {
              vendor_type: { type: :string },
              company_name: { type: :string },
              individual_name: { type: :string },
              phone_number: { type: :string },
              email: { type: :string },
              website: { type: :string },
              license: { type: :string },
              notes: { type: :string },
              is_favorite: { type: :boolean }
            }
          }
        },
        required: [ 'contact' ]
      }

      response(200, 'successful') do
        let(:contact_payload) { { contact: { company_name: 'Updated Co' } } }
        schema type: :object,
               properties: {
                 contact: { type: :object }
               }
        run_test!
      end
    end

    delete('Delete contact') do
      tags 'Contacts'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'successful') do
        schema type: :object,
               properties: {
                 message: { type: :string }
               }
        run_test!
      end
    end
  end

  path '/contacts/{id}/toggle_favorite' do
    parameter name: :id, in: :path, type: :string

    patch('Toggle contact favorite') do
      tags 'Contacts'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'successful') do
        schema type: :object,
               properties: {
                 contact: { type: :object }
               }
        run_test!
      end
    end
  end

  path '/contacts/search' do
    get('Search contacts') do
      tags 'Contacts'
      security [ { bearerAuth: [] } ]
      produces 'application/json'
      parameter name: :q, in: :query, type: :string, required: false

      response(200, 'successful') do
        schema type: :object,
               properties: {
                 contacts: {
                   type: :array,
                   items: { type: :object }
                 }
               }
        run_test!
      end
    end
  end

  path '/contacts/stats' do
    get('Get contact statistics') do
      tags 'Contacts'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'successful') do
        schema type: :object,
               properties: {
                 total_contacts: { type: :integer },
                 favorite_contacts: { type: :integer },
                 imported_contacts: { type: :integer },
                 manual_contacts: { type: :integer }
               }
        run_test!
      end
    end
  end
end
