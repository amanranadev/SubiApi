require 'rails_helper'
require 'swagger_helper'

RSpec.describe 'Users', type: :request do
  let(:user) { create(:user) }
  let(:other_user) { create(:user) }
  let(:admin_user) { create(:user, :admin) }
  let(:headers) { auth_headers(user)[0] }
  let(:admin_headers) { auth_headers(admin_user)[0] }

  let(:valid_attributes) do
    {
      email: 'newuser@example.com',
      password: 'password123',
      name: 'John',
      last_name: 'Doe',
      nickname: 'johndoe'
    }
  end

  let(:invalid_attributes) do
    {
      email: 'invalid-email',
      password: 'short'
    }
  end

  path '/users' do
    get('List Users') do
      tags 'Users'
      description 'Get all users (admin only)'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'successful') do
        schema type: :array,
               items: {
                 type: :object,
                 properties: {
                   id: { type: :string },
                   email: { type: :string },
                   name: { type: :string },
                   lastName: { type: :string },
                   nickname: { type: :string },
                   picture: { type: :string, nullable: true },
                   onboardingCompleted: { type: :boolean },
                   startedOnboarding: { type: :boolean },
                   createdAt: { type: :string, format: :datetime },
                   updatedAt: { type: :string, format: :datetime }
                 }
               }

        let(:Authorization) { admin_headers['Authorization'] }

        before do
          create_list(:user, 3)
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data).to be_an(Array)
          expect(data.size).to be >= 4 # admin_user + 3 created users
        end
      end

      response(403, 'forbidden for non-admin users') do
        let(:Authorization) { headers['Authorization'] }
        run_test!
      end

      response(401, 'unauthorized') do
        let(:Authorization) { 'Bearer invalid_token' }
        run_test!
      end
    end

    post('Create User') do
      tags 'Users'
      description 'Create a new user'
      security [ { bearerAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'

      parameter name: :user_data, in: :body, schema: {
        type: :object,
        properties: {
          email: { type: :string, format: :email },
          password: { type: :string, minLength: 6 },
          name: { type: :string },
          last_name: { type: :string },
          nickname: { type: :string }
        },
        required: [ 'email', 'password' ]
      }

      response(201, 'user created') do
        schema type: :object,
               properties: {
                 id: { type: :string },
                 email: { type: :string },
                 name: { type: :string },
                 lastName: { type: :string },
                 nickname: { type: :string },
                 onboardingCompleted: { type: :boolean },
                 startedOnboarding: { type: :boolean },
                 teams: {
                   type: :array,
                   items: {
                     type: :object,
                     properties: {
                       id: { type: :string },
                       name: { type: :string, nullable: true }
                     }
                   }
                 }
               }

        let(:Authorization) { admin_headers['Authorization'] }
        let(:user_data) do
          {
            user: valid_attributes
          }
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['email']).to eq('newuser@example.com')
          expect(data['teams']).to be_an(Array)
          expect(data['teams'].size).to eq(1)
        end
      end

      response(422, 'invalid request') do
        let(:Authorization) { admin_headers['Authorization'] }
        let(:user_data) { invalid_attributes }
        run_test!
      end
    end
  end

  path '/users/{id}' do
    parameter name: 'id', in: :path, type: :string, description: 'User ID'

    get('Show User') do
      tags 'Users'
      description 'Get a specific user'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'successful') do
        schema type: :object,
               properties: {
                 id: { type: :string },
                 email: { type: :string },
                 name: { type: :string },
                 lastName: { type: :string },
                 nickname: { type: :string },
                 picture: { type: :string, nullable: true },
                 onboardingCompleted: { type: :boolean },
                 startedOnboarding: { type: :boolean },
                 teams: {
                   type: :array,
                   items: {
                     type: :object,
                     properties: {
                       id: { type: :string },
                       name: { type: :string, nullable: true }
                     }
                   }
                 }
               }

        let(:id) { user.id }
        let(:Authorization) { headers['Authorization'] }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to eq(user.id)
          expect(data['email']).to eq(user.email)
        end
      end

      response(403, 'forbidden when accessing other user') do
        let(:id) { other_user.id }
        let(:Authorization) { headers['Authorization'] }
        run_test!
      end
    end

    put('Update User') do
      tags 'Users'
      description 'Update an existing user'
      security [ { bearerAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'

      parameter name: :user_data, in: :body, schema: {
        type: :object,
        properties: {
          user: {
            type: :object,
            properties: {
              name: { type: :string },
              last_name: { type: :string },
              nickname: { type: :string },
              onboarding_completed: { type: :boolean }
            }
          }
        }
      }

      response(200, 'successful') do
        let(:id) { user.id }
        let(:Authorization) { headers['Authorization'] }
        let(:user_data) do
          {
            user: {
              name: 'Updated Name',
              last_name: 'Updated Last Name'
            }
          }
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['name']).to eq('Updated Name')
          expect(data['lastName']).to eq('Updated Last Name')
        end
      end

      response(403, 'forbidden when updating other user') do
        let(:id) { other_user.id }
        let(:Authorization) { headers['Authorization'] }
        let(:user_data) { { user: { name: 'Hacker' } } }
        run_test!
      end
    end

    delete('Delete User') do
      tags 'Users'
      description 'Delete a user'
      security [ { bearerAuth: [] } ]

      response(204, 'successful') do
        let(:id) { create(:user).id }
        let(:Authorization) { admin_headers['Authorization'] }
        run_test!
      end

      response(403, 'forbidden for non-admin') do
        let(:id) { other_user.id }
        let(:Authorization) { headers['Authorization'] }
        run_test!
      end
    end
  end

  path '/users/{id}/onboarding' do
    parameter name: 'id', in: :path, type: :string, description: 'User ID'

    patch('Update User Onboarding') do
      tags 'Users'
      description 'Update user onboarding status'
      security [ { bearerAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'

      parameter name: :onboarding_data, in: :body, schema: {
        type: :object,
        properties: {
          onboardingCompleted: { type: :boolean },
          startedOnboarding: { type: :boolean }
        }
      }

      response(200, 'successful') do
        schema type: :object,
               properties: {
                 id: { type: :string },
                 onboardingCompleted: { type: :boolean },
                 startedOnboarding: { type: :boolean }
               }

        let(:id) { user.id }
        let(:Authorization) { headers['Authorization'] }
        let(:onboarding_data) do
          {
            onboardingCompleted: true,
            startedOnboarding: true
          }
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['onboardingCompleted']).to be true
          expect(data['startedOnboarding']).to be true
        end
      end

      response(403, 'forbidden when updating other user') do
        let(:id) { other_user.id }
        let(:Authorization) { headers['Authorization'] }
        let(:onboarding_data) { { onboardingCompleted: true } }
        run_test!
      end
    end
  end

  describe 'camelCase parameter handling' do
    it 'handles camelCase parameters in create' do
      post '/users', params: {
        email: 'camelcase@example.com',
        password: 'password123',
        firstName: 'Camel',
        lastName: 'Case',
        onboardingCompleted: false
      }, headers: admin_headers

      expect(response).to have_http_status(201)
      data = JSON.parse(response.body)
      expect(data['name']).to eq('Camel')
      expect(data['lastName']).to eq('Case')
    end

    it 'handles nested camelCase parameters in update' do
      put "/users/#{user.id}", params: {
        user: {
          firstName: 'Updated',
          lastName: 'Name'
        }
      }, headers: headers

      expect(response).to have_http_status(200)
      data = JSON.parse(response.body)
      expect(data['name']).to eq('Updated')
      expect(data['lastName']).to eq('Name')
    end

    it 'handles first_team_name parameter in update' do
      # Ensure the user has a team
      team = create(:team)
      user.teams << team

      put "/users/#{user.id}", params: {
        user: {
          name: 'User Name'
        },
        first_team_name: 'My Awesome Team'
      }, headers: headers

      expect(response).to have_http_status(200)
      user.reload
      expect(user.teams.first.name).to eq('My Awesome Team')
    end
  end

  describe 'authorization' do
    context 'as a regular user' do
      it 'can access their own profile' do
        get "/users/#{user.id}", headers: headers
        expect(response).to have_http_status(200)
      end

      it 'cannot access other users profiles' do
        get "/users/#{other_user.id}", headers: headers
        expect(response).to have_http_status(403)
      end

      it 'can update their own profile' do
        put "/users/#{user.id}", params: { user: { name: 'New Name' } }, headers: headers
        expect(response).to have_http_status(200)
      end

      it 'cannot update other users profiles' do
        put "/users/#{other_user.id}", params: { user: { name: 'Hacked' } }, headers: headers
        expect(response).to have_http_status(403)
      end

      it 'cannot delete users' do
        delete "/users/#{other_user.id}", headers: headers
        expect(response).to have_http_status(403)
      end

      it 'cannot list all users' do
        get '/users', headers: headers
        expect(response).to have_http_status(403)
      end
    end

    context 'as an admin user' do
      it 'can list all users' do
        get '/users', headers: admin_headers
        expect(response).to have_http_status(200)
      end

      it 'can access any user profile' do
        get "/users/#{other_user.id}", headers: admin_headers
        expect(response).to have_http_status(200)
      end

      it 'can delete users' do
        user_to_delete = create(:user)
        delete "/users/#{user_to_delete.id}", headers: admin_headers
        expect(response).to have_http_status(204)
        expect(User.find_by(id: user_to_delete.id)).to be_nil
      end
    end
  end
end
