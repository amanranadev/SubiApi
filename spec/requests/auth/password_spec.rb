require 'rails_helper'
require 'swagger_helper'

RSpec.describe 'Password Reset', type: :request do
  let(:user) { create(:user, password: 'password123') }

  path '/auth/password' do
    post('Request Password Reset') do
      tags 'Authentication'
      description 'Send password reset instructions to user email'
      consumes 'application/json'
      produces 'application/json'

      parameter name: :email_data, in: :body, schema: {
        '$ref' => '#/components/schemas/ForgotPasswordRequest'
      }

      response(200, 'instructions sent') do
        schema '$ref' => '#/components/schemas/ForgotPasswordResponse'

        let(:email_data) { { email: user.email } }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['message']).to match(/Password reset instructions sent to your email/)
        end
      end
    end

    put('Reset Password') do
      tags 'Authentication'
      description 'Reset user password with token'
      consumes 'application/json'
      produces 'application/json'

      parameter name: :reset_data, in: :body, schema: {
        type: :object,
        properties: {
          token: { type: :string, description: 'Password reset token from email' },
          password: { type: :string, format: :password, example: 'newpassword123' },
          password_confirmation: { type: :string, format: :password, example: 'newpassword123' }
        },
        required: [ 'token', 'password', 'password_confirmation' ]
      }

      response(200, 'password reset successful') do
        schema type: :object,
               properties: {
                 message: { type: :string, example: 'Password reset successfully' }
               }

        let(:reset_data) do
          raw_token, hashed_token = Devise.token_generator.generate(User, :reset_password_token)
          user.reset_password_token = hashed_token
          user.reset_password_sent_at = Time.now.utc
          user.save(validate: false)

          {
            token: raw_token,
            password: 'newpassword123',
            password_confirmation: 'newpassword123'
          }
        end

        run_test!
      end

      response(422, 'invalid token or passwords') do
        let(:reset_data) do
          {
            token: 'invalid_token',
            password: 'password',
            password_confirmation: 'different'
          }
        end

        run_test!
      end
    end
  end

  path '/auth/password/validate' do
    get('Validate Reset Token') do
      tags 'Authentication'
      description 'Validate if a password reset token is valid'
      produces 'application/json'

      parameter name: :token, in: :query, type: :string, required: true, description: 'Password reset token'

      response(200, 'token valid') do
        schema type: :object,
               properties: {
                 valid: { type: :boolean, example: true }
               }

        let(:token) do
          raw_token, hashed_token = Devise.token_generator.generate(User, :reset_password_token)
          user.reset_password_token = hashed_token
          user.reset_password_sent_at = Time.now.utc
          user.save(validate: false)
          raw_token
        end

        run_test!
      end

      response(422, 'token invalid') do
        let(:token) { 'invalid_token' }
        run_test!
      end
    end
  end

  describe 'GET /auth/password/validate' do
    context 'with valid token' do
      before do
        # Generate a reset token
        raw_token, hashed_token = Devise.token_generator.generate(User, :reset_password_token)
        user.reset_password_token = hashed_token
        user.reset_password_sent_at = Time.now.utc
        user.save(validate: false)

        get '/auth/password/validate', params: { token: raw_token }
      end

      it 'returns status code 200' do
        expect(response).to have_http_status(200)
      end

      it 'returns valid: true' do
        expect(json['valid']).to be true
      end
    end

    context 'with invalid token' do
      before { get '/auth/password/validate', params: { token: 'invalid_token' } }

      it 'returns status code 422' do
        expect(response).to have_http_status(422)
      end

      it 'returns valid: false' do
        expect(json['valid']).to be false
      end
    end

    context 'with expired token' do
      before do
        # Generate a reset token
        raw_token, hashed_token = Devise.token_generator.generate(User, :reset_password_token)
        user.reset_password_token = hashed_token
        user.reset_password_sent_at = 7.days.ago # Expired token
        user.save(validate: false)

        get '/auth/password/validate', params: { token: raw_token }
      end

      it 'returns status code 422' do
        expect(response).to have_http_status(422)
      end

      it 'returns valid: false' do
        expect(json['valid']).to be false
      end
    end
  end

  describe 'PUT /auth/password' do
    context 'with valid token and matching passwords' do
      before do
        # Generate a reset token
        raw_token, hashed_token = Devise.token_generator.generate(User, :reset_password_token)
        user.reset_password_token = hashed_token
        user.reset_password_sent_at = Time.now.utc
        user.save(validate: false)

        put '/auth/password', params: {
          token: raw_token,
          password: 'new_password123',
          password_confirmation: 'new_password123'
        }
      end

      it 'returns status code 200' do
        expect(response).to have_http_status(200)
      end

      it 'returns a success message' do
        expect(json['message']).to match(/Password has been reset successfully/)
      end

      it 'updates the user password' do
        user.reload
        expect(user.valid_password?('new_password123')).to be true
      end

      it 'clears the reset password token' do
        user.reload
        expect(user.reset_password_token).to be_nil
      end
    end

    context 'with valid token but non-matching passwords' do
      before do
        # Generate a reset token
        raw_token, hashed_token = Devise.token_generator.generate(User, :reset_password_token)
        user.reset_password_token = hashed_token
        user.reset_password_sent_at = Time.now.utc
        user.save(validate: false)

        put '/auth/password', params: {
          token: raw_token,
          password: 'new_password123',
          password_confirmation: 'different_password'
        }
      end

      it 'returns status code 422' do
        expect(response).to have_http_status(422)
      end

      it 'returns an error message' do
        expect(json['error']).to match(/Passwords do not match or are empty/)
      end

      it 'does not update the user password' do
        user.reload
        expect(user.valid_password?('password123')).to be true
      end
    end

    context 'with invalid token' do
      before do
        put '/auth/password', params: {
          token: 'invalid_token',
          password: 'new_password123',
          password_confirmation: 'new_password123'
        }
      end

      it 'returns status code 422' do
        expect(response).to have_http_status(422)
      end

      it 'returns an error message' do
        expect(json['error']).to match(/Invalid or expired token/)
      end
    end

    context 'with expired token' do
      before do
        # Generate a reset token
        raw_token, hashed_token = Devise.token_generator.generate(User, :reset_password_token)
        user.reset_password_token = hashed_token
        user.reset_password_sent_at = 7.days.ago # Expired token
        user.save(validate: false)

        put '/auth/password', params: {
          token: raw_token,
          password: 'new_password123',
          password_confirmation: 'new_password123'
        }
      end

      it 'returns status code 422' do
        expect(response).to have_http_status(422)
      end

      it 'returns an error message' do
        expect(json['error']).to match(/Invalid or expired token/)
      end

      it 'does not update the user password' do
        user.reload
        expect(user.valid_password?('password123')).to be true
      end
    end
  end
end
