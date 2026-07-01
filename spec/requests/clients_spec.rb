require 'rails_helper'
require 'swagger_helper'

RSpec.describe "Clients", type: :request do
  let(:user) { create(:user) }
  let(:headers) { { 'Accept' => 'application/json' } }

  before do
    sign_in user
  end

  path '/clients' do
    get('List Clients') do
      tags 'Clients'
      description 'Get all clients for the authenticated user'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'successful') do
        schema type: :array,
               items: {
                 type: :object,
                 properties: {
                   id: { type: :string },
                   name: { type: :string },
                   address: { type: :string },
                   city: { type: :string },
                   state: { type: :string },
                   zip_code: { type: :string },
                   email: { type: :string },
                   phone: { type: :string },
                   created_at: { type: :string, format: :datetime },
                   updated_at: { type: :string, format: :datetime }
                 }
               }

        let(:Authorization) { auth_headers(user)[0]['Authorization'] }

        before do
          create_list(:client, 3, :for_user, owner: user)
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data.size).to eq(3)
        end
      end
    end

    post('Create Client') do
      tags 'Clients'
      description 'Create a new client'
      security [ { bearerAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'

      parameter name: :client_data, in: :body, schema: {
        type: :object,
        properties: {
          name: { type: :string, example: 'John Doe' },
          address: { type: :string, example: '123 Main St' },
          city: { type: :string, example: 'New York' },
          state: { type: :string, example: 'NY' },
          zip_code: { type: :string, example: '10001' },
          email: { type: :string, format: :email, example: 'john@example.com' },
          phone: { type: :string, example: '123-456-7890' }
        },
        required: [ 'name' ]
      }

      response(201, 'client created') do
        let(:Authorization) { auth_headers(user)[0]['Authorization'] }
        let(:client_data) do
          {
            name: "Test Client",
            address: "123 Test St",
            city: "Test City",
            state: "TS",
            zip_code: "12345",
            email: "test@example.com",
            phone: "123-456-7890"
          }
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['name']).to eq('Test Client')
        end
      end

      response(422, 'invalid request') do
        let(:Authorization) { auth_headers(user)[0]['Authorization'] }
        let(:client_data) { { name: '' } }
        run_test!
      end
    end
  end

  path '/clients/{id}' do
    parameter name: 'id', in: :path, type: :string, description: 'Client ID'

    get('Show Client') do
      tags 'Clients'
      description 'Get a specific client'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'successful') do
        schema type: :object,
               properties: {
                 id: { type: :string },
                 name: { type: :string },
                 address: { type: :string },
                 city: { type: :string },
                 state: { type: :string },
                 zip_code: { type: :string },
                 email: { type: :string },
                 phone: { type: :string },
                 created_at: { type: :string, format: :datetime },
                 updated_at: { type: :string, format: :datetime }
               }

        let(:client) { create(:client, :for_user, owner: user) }
        let(:id) { client.id }
        let(:Authorization) { auth_headers(user)[0]['Authorization'] }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to eq(client.id)
        end
      end

      response(404, 'not found') do
        let(:id) { '999999' }
        let(:Authorization) { auth_headers(user)[0]['Authorization'] }
        run_test!
      end
    end

    put('Update Client') do
      tags 'Clients'
      description 'Update an existing client'
      security [ { bearerAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'

      parameter name: :client_data, in: :body, schema: {
        type: :object,
        properties: {
          name: { type: :string },
          address: { type: :string },
          city: { type: :string },
          state: { type: :string },
          zip_code: { type: :string },
          email: { type: :string, format: :email },
          phone: { type: :string }
        }
      }

      response(200, 'successful') do
        let(:client) { create(:client, :for_user, owner: user) }
        let(:id) { client.id }
        let(:Authorization) { auth_headers(user)[0]['Authorization'] }
        let(:client_data) { { name: 'Updated Name' } }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['name']).to eq('Updated Name')
        end
      end

      response(422, 'invalid request') do
        let(:client) { create(:client, :for_user, owner: user) }
        let(:id) { client.id }
        let(:Authorization) { auth_headers(user)[0]['Authorization'] }
        let(:client_data) { { name: '' } }
        run_test!
      end
    end

    delete('Delete Client') do
      tags 'Clients'
      description 'Delete a client'
      security [ { bearerAuth: [] } ]

      response(204, 'no content') do
        let(:client) { create(:client, :for_user, owner: user) }
        let(:id) { client.id }
        let(:Authorization) { auth_headers(user)[0]['Authorization'] }

        run_test!
      end
    end
  end

  describe "POST /clients" do
    let(:valid_attributes) do
      {
        name: "Test Client",
        address: "123 Test St",
        city: "Test City",
        state: "TS",
        zip_code: "12345",
        email: "test@example.com",
        phone: "123-456-7890"
      }
    end

    let(:invalid_attributes) do
      {
        name: "",
        address: "",
        city: "",
        state: "",
        zip_code: "",
        email: "",
        phone: ""
      }
    end

    it "creates a new client with valid attributes" do
      expect {
        post "/clients", params: valid_attributes, headers: headers
      }.to change(Client, :count).by(1)

      expect(response).to have_http_status(:created)
      expect(JSON.parse(response.body)["name"]).to eq("Test Client")
    end

    it "does not create a client with invalid attributes" do
      expect {
        post "/clients", params: invalid_attributes, headers: headers
      }.not_to change(Client, :count)

      expect(response).to have_http_status(:unprocessable_entity)
      expect(JSON.parse(response.body)["errors"]).to be_present
    end
  end

  describe "PUT /clients/:id" do
    let(:client) { create(:client, :for_user, owner: user) }

    it "updates the client with valid attributes" do
      put "/clients/#{client.id}", params: { name: "Updated Name" }, headers: headers

      expect(response).to have_http_status(:success)
      expect(JSON.parse(response.body)["name"]).to eq("Updated Name")
      expect(client.reload.name).to eq("Updated Name")
    end

    it "does not update the client with invalid attributes" do
      put "/clients/#{client.id}", params: { name: "" }, headers: headers

      expect(response).to have_http_status(:unprocessable_entity)
      expect(JSON.parse(response.body)["errors"]).to be_present
      expect(client.reload.name).not_to eq("")
    end
  end

  describe "DELETE /clients/:id" do
    let!(:client) { create(:client, :for_user, owner: user) }

    it "deletes the client" do
      expect {
        delete "/clients/#{client.id}", headers: headers
      }.to change(Client, :count).by(-1)

      expect(response).to have_http_status(:no_content)
    end
  end
end
