require 'rails_helper'
require 'swagger_helper'

RSpec.describe 'Auth Profile', type: :request do
  path '/auth/profile' do
    get('Get User Profile') do
      tags 'Authentication'
      description 'Get the authenticated user\'s profile information'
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
                 picture: { type: :string },
                 subscription: { type: :string },
                 onboardingCompleted: { type: :boolean },
                 startedOnboarding: { type: :boolean },
                 teams: {
                   type: :array,
                   items: {
                     type: :object,
                     properties: {
                       id: { type: :string },
                       name: { type: :string }
                     }
                   }
                 }
               }

        let(:user) { create(:user) }
        let(:auth_data) { auth_headers(user) }
        let(:Authorization) { auth_data[0]['Authorization'] }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to eq(user.id)
          expect(data['email']).to eq(user.email)
          expect(data['teams']).to be_an(Array)
        end
      end

      response(401, 'unauthorized') do
        schema type: :object,
               properties: {
                 error: { type: :string, example: 'Unauthorized' }
               }

        let(:Authorization) { 'Bearer invalid_token' }
        run_test!
      end
    end
  end

  describe 'GET /auth/profile' do
    let(:user) { create(:user) }
    let(:auth_data) { auth_headers(user) }
    let(:headers) { auth_data[0] }
    let(:invalid_headers) { invalid_auth_headers }
    let(:expired_headers) { expired_token_headers(user) }

    context 'with valid token' do
      before { get '/auth/profile', headers: headers }

      it 'returns status code 200' do
        expect(response).to have_http_status(200)
      end

      it 'returns user information' do
        expect(json['id']).to eq(user.id)
        expect(json['email']).to eq(user.email)
        expect(json['name']).to eq(user.name)
        expect(json['lastName']).to eq(user.last_name)
        expect(json['nickname']).to eq(user.nickname)
        expect(json['picture']).to eq(user.picture)
        expect(json['subscription']).to eq(user.subscription_plan.name)
        expect(json['onboardingCompleted']).to eq(user.onboarding_completed)
        expect(json['startedOnboarding']).to eq(user.started_onboarding)
        expect(json['teams']).to be_an(Array)
        user.teams.each do |team|
          expect(json['teams']).to include({ "id" => team.id, "name" => team.name, "logo" => team.logo_url })
        end
      end
    end

    context 'with invalid token' do
      before { get '/auth/profile', headers: invalid_headers }

      it 'returns status code 401' do
        expect(response).to have_http_status(401)
      end

      it 'returns an error message' do
        expect(json['error']).to match(/Unauthorized/)
      end
    end

    context 'with expired token' do
      before { get '/auth/profile', headers: expired_headers }

      it 'returns status code 401' do
        expect(response).to have_http_status(401)
      end

      it 'returns an error message' do
        expect(json['error']).to match(/Unauthorized/)
      end
    end

    context 'without token' do
      before { get '/auth/profile' }

      it 'returns status code 401' do
        expect(response).to have_http_status(401)
      end

      it 'returns an error message' do
        expect(json['error']).to match(/Unauthorized/)
      end
    end
  end
end
