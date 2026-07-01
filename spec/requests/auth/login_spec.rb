require 'rails_helper'
require 'swagger_helper'

RSpec.describe 'Auth Login', type: :request do
  path '/auth/login' do
    post('User Login') do
      tags 'Authentication'
      description 'Authenticate a user and return a JWT token'
      consumes 'application/json'
      produces 'application/json'

      parameter name: :credentials, in: :body, schema: {
        '$ref' => '#/components/schemas/AuthLoginRequest'
      }

      response(200, 'successful login') do
        schema '$ref' => '#/components/schemas/AuthLoginResponse'

        let(:user) { create(:user, password: 'password123') }
        let(:credentials) { { email: user.email, password: 'password123' } }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['token']).not_to be_nil
          expect(data['user']['id']).to eq(user.id)
          expect(data['user']['email']).to eq(user.email)
        end
      end

      response(401, 'invalid credentials') do
        schema '$ref' => '#/components/schemas/ErrorResponse'

        let(:user) { create(:user, password: 'password123') }
        let(:credentials) { { email: user.email, password: 'wrong_password' } }

        run_test!
      end
    end
  end

  path '/auth/oauth_providers' do
    get('Get OAuth Providers') do
      tags 'Authentication'
      description 'Get list of available OAuth providers'
      produces 'application/json'

      response(200, 'successful') do
        schema type: :object,
               properties: {
                 providers: {
                   type: :array,
                   items: {
                     type: :object,
                     properties: {
                       name: { type: :string, example: 'google' },
                       display_name: { type: :string, example: 'Google' },
                       authorize_url: { type: :string, example: '/api/auth/google_oauth2' }
                     }
                   }
                 }
               }

        run_test!
      end
    end
  end

  describe 'POST /auth/login' do
    let(:user) { create(:user, password: 'password123') }
    let(:valid_credentials) { { email: user.email, password: 'password123' } }
    let(:invalid_credentials) { { email: user.email, password: 'wrong_password' } }
    let(:nonexistent_user) { { email: 'nonexistent@example.com', password: 'password123' } }

    context 'with valid credentials' do
      before { post '/auth/login', params: valid_credentials }

      it 'returns status code 200' do
        expect(response).to have_http_status(200)
      end

      it 'returns a JWT token' do
        expect(json['token']).not_to be_nil
      end

      it 'returns user information' do
        expect(json['user']['id']).to eq(user.id)
        expect(json['user']['email']).to eq(user.email)
        expect(json['user']['name']).to eq(user.name)
        expect(json['user']['lastName']).to eq(user.last_name)
        expect(json['user']['nickname']).to eq(user.nickname)
        expect(json['user']['picture']).to eq(user.picture)
        expect(json['user']['subscription']).to eq(user.subscription_plan.name)
        expect(json['user']['onboardingCompleted']).to eq(user.onboarding_completed)
        expect(json['user']['startedOnboarding']).to eq(user.started_onboarding)
        expect(json['user']['teams']).to be_an(Array)
        user.teams.each do |team|
          expect(json['user']['teams']).to include({ "id" => team.id, "name" => team.name, "logo" => team.logo_url })
        end
      end
    end

    context 'with invalid password' do
      before { post '/auth/login', params: invalid_credentials }

      it 'returns status code 401' do
        expect(response).to have_http_status(401)
      end

      it 'returns an error message' do
        expect(json['error']).to match(/Invalid email or password/)
      end
    end

    context 'with nonexistent user' do
      before { post '/auth/login', params: nonexistent_user }

      it 'returns status code 401' do
        expect(response).to have_http_status(401)
      end

      it 'returns an error message' do
        expect(json['error']).to match(/Invalid email or password/)
      end
    end
  end
end
