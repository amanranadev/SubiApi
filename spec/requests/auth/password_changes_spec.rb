require 'rails_helper'
require 'swagger_helper'

RSpec.describe 'Password Changes', type: :request do
  let(:user) { create(:user, password: 'current_password123') }
  let(:headers) { auth_headers(user)[0] }

  path '/auth/change-password' do
    post('Change Password') do
      tags 'Authentication'
      description 'Change user password with current password validation'
      security [ { bearerAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'

      parameter name: :password_data, in: :body, schema: {
        '$ref' => '#/components/schemas/ChangePasswordRequest'
      }

      response(200, 'password changed successfully') do
        schema '$ref' => '#/components/schemas/ChangePasswordResponse'

        let(:Authorization) { auth_headers(user)[0]['Authorization'] }
        let(:password_data) do
          {
            current_password: 'current_password123',
            new_password: 'NewPassword123!',
            new_password_confirmation: 'NewPassword123!'
          }
        end

        run_test! do |response|
          expect(response).to have_http_status(200)
          expect(json['message']).to eq('Password has been changed successfully')

          # Verify password was actually changed
          user.reload
          expect(user.valid_password?('NewPassword123!')).to be true
          expect(user.valid_password?('current_password123')).to be false
        end
      end

      response(401, 'unauthorized') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:Authorization) { nil }
        let(:password_data) do
          {
            current_password: 'current_password123',
            new_password: 'new_password123',
            new_password_confirmation: 'new_password123'
          }
        end

        let(:headers) { {} }

        run_test! do |response|
          expect(response).to have_http_status(401)
        end
      end

      response(422, 'invalid current password') do
        schema '$ref' => '#/components/schemas/ChangePasswordErrorResponse'

        let(:Authorization) { auth_headers(user)[0]['Authorization'] }
        let(:password_data) do
          {
            current_password: 'wrong_password',
            new_password: 'NewPassword123!',
            new_password_confirmation: 'NewPassword123!'
          }
        end

        run_test! do |response|
          expect(response).to have_http_status(422)
          expect(json['error']).to eq('Current password is incorrect')

          # Verify password was not changed
          user.reload
          expect(user.valid_password?('current_password123')).to be true
        end
      end

      response(422, 'passwords do not match') do
        schema '$ref' => '#/components/schemas/ChangePasswordErrorResponse'

        let(:Authorization) { auth_headers(user)[0]['Authorization'] }
        let(:password_data) do
          {
            current_password: 'current_password123',
            new_password: 'NewPassword123!',
            new_password_confirmation: 'different_password'
          }
        end

        run_test! do |response|
          expect(response).to have_http_status(422)
          expect(json['error']).to eq('New password and confirmation do not match')
        end
      end

      response(422, 'password too weak') do
        schema '$ref' => '#/components/schemas/ChangePasswordErrorResponse'

        let(:Authorization) { auth_headers(user)[0]['Authorization'] }
        let(:password_data) do
          {
            current_password: 'current_password123',
            new_password: 'short',
            new_password_confirmation: 'short'
          }
        end

        run_test! do |response|
          expect(response).to have_http_status(422)
          expect(json['error']).to eq('Password is too weak')
          expect(json['feedback']).to be_an(Array)
        end
      end

      response(422, 'same password') do
        schema '$ref' => '#/components/schemas/ChangePasswordErrorResponse'

        let(:Authorization) { auth_headers(user)[0]['Authorization'] }
        let(:password_data) do
          {
            current_password: 'current_password123',
            new_password: 'current_password123',
            new_password_confirmation: 'current_password123'
          }
        end

        run_test! do |response|
          expect(response).to have_http_status(422)
          expect(json['error']).to eq('New password must be different from current password')
        end
      end

      response(422, 'unprocessable entity') do
        schema '$ref' => '#/components/schemas/ChangePasswordErrorResponse'

        let(:Authorization) { auth_headers(user)[0]['Authorization'] }
        let(:password_data) do
          {
            current_password: 'current_password123',
            new_password: '',
            new_password_confirmation: ''
          }
        end

        run_test! do |response|
          expect(response).to have_http_status(422)
          expect(json['error']).to eq('Current password, new password, and confirmation are required')
        end
      end
    end
  end

  path '/auth/password-strength' do
    get('Check Password Strength') do
      tags 'Authentication'
      description 'Check password strength without changing it'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      parameter name: :password, in: :query, type: :string, required: true, description: 'Password to check'

      response(200, 'password strength checked') do
        schema type: :object,
               properties: {
                 strength: { type: :string, example: 'strong' },
                 score: { type: :integer, example: 5 },
                 feedback: { type: :array, items: { type: :string } },
                 valid: { type: :boolean, example: true }
               }

        let(:Authorization) { auth_headers(user)[0]['Authorization'] }
        let(:password) { 'StrongPassword123!' }

        run_test! do |response|
          expect(response).to have_http_status(200)
          expect(json['strength']).to eq('strong')
          expect(json['score']).to eq(5)
          expect(json['valid']).to be true
          expect(json['feedback']).to be_empty
        end
      end

      response(200, 'weak password') do
        let(:Authorization) { auth_headers(user)[0]['Authorization'] }
        let(:password) { 'weak' }

        run_test! do |response|
          expect(response).to have_http_status(200)
          expect(json['strength']).to eq('weak')
          expect(json['score']).to be < 3
          expect(json['valid']).to be false
          expect(json['feedback']).not_to be_empty
        end
      end

      response(422, 'missing password') do
        schema type: :object,
               properties: {
                 error: { type: :string, example: 'Password is required' }
               }

        let(:Authorization) { auth_headers(user)[0]['Authorization'] }
        let(:password) { '' }

        run_test! do |response|
          expect(response).to have_http_status(422)
          expect(json['error']).to eq('Password is required')
        end
      end
    end
  end

  describe 'POST /auth/change-password' do
    context 'with valid parameters' do
      before do
        post '/auth/change-password', params: {
          current_password: 'current_password123',
          new_password: 'new_password123',
          new_password_confirmation: 'new_password123'
        }, headers: headers
      end

      it 'returns status code 200' do
        expect(response).to have_http_status(200)
      end

      it 'returns success message' do
        expect(json['message']).to eq('Password has been changed successfully')
      end

      it 'updates the user password' do
        user.reload
        expect(user.valid_password?('new_password123')).to be true
        expect(user.valid_password?('current_password123')).to be false
      end
    end

    context 'with invalid current password' do
      before do
        post '/auth/change-password', params: {
          current_password: 'wrong_password',
          new_password: 'new_password123',
          new_password_confirmation: 'new_password123'
        }, headers: headers
      end

      it 'returns status code 422' do
        expect(response).to have_http_status(422)
      end

      it 'returns error message' do
        expect(json['error']).to eq('Current password is incorrect')
      end

      it 'does not update the user password' do
        user.reload
        expect(user.valid_password?('current_password123')).to be true
        expect(user.valid_password?('new_password123')).to be false
      end
    end

    context 'with non-matching passwords' do
      before do
        post '/auth/change-password', params: {
          current_password: 'current_password123',
          new_password: 'new_password123',
          new_password_confirmation: 'different_password'
        }, headers: headers
      end

      it 'returns status code 422' do
        expect(response).to have_http_status(422)
      end

      it 'returns error message' do
        expect(json['error']).to eq('New password and confirmation do not match')
      end
    end

    context 'with weak password' do
      before do
        post '/auth/change-password', params: {
          current_password: 'current_password123',
          new_password: 'short',
          new_password_confirmation: 'short'
        }, headers: headers
      end

      it 'returns status code 422' do
        expect(response).to have_http_status(422)
      end

      it 'returns error message' do
        expect(json['error']).to eq('Password is too weak')
        expect(json['feedback']).to be_an(Array)
      end
    end

    context 'with same password' do
      before do
        post '/auth/change-password', params: {
          current_password: 'current_password123',
          new_password: 'current_password123',
          new_password_confirmation: 'current_password123'
        }, headers: headers
      end

      it 'returns status code 422' do
        expect(response).to have_http_status(422)
      end

      it 'returns error message' do
        expect(json['error']).to eq('New password must be different from current password')
      end
    end

    context 'without authentication' do
      before do
        post '/auth/change-password', params: {
          current_password: 'current_password123',
          new_password: 'new_password123',
          new_password_confirmation: 'new_password123'
        }
      end

      it 'returns status code 401' do
        expect(response).to have_http_status(401)
      end
    end
  end

  describe 'GET /auth/password-strength' do
    context 'with strong password' do
      before do
        get '/auth/password-strength', params: { password: 'StrongPassword123!' }, headers: headers
      end

      it 'returns status code 200' do
        expect(response).to have_http_status(200)
      end

      it 'returns strong strength' do
        expect(json['strength']).to eq('strong')
        expect(json['score']).to eq(5)
        expect(json['valid']).to be true
      end
    end

    context 'with weak password' do
      before do
        get '/auth/password-strength', params: { password: 'weak' }, headers: headers
      end

      it 'returns status code 200' do
        expect(response).to have_http_status(200)
      end

      it 'returns weak strength' do
        expect(json['strength']).to eq('weak')
        expect(json['score']).to be < 3
        expect(json['valid']).to be false
        expect(json['feedback']).not_to be_empty
      end
    end

    context 'with empty password' do
      before do
        get '/auth/password-strength', params: { password: '' }, headers: headers
      end

      it 'returns status code 422' do
        expect(response).to have_http_status(422)
      end

      it 'returns error message' do
        expect(json['error']).to eq('Password is required')
      end
    end
  end
end
