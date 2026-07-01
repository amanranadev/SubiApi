require 'rails_helper'
require 'swagger_helper'

RSpec.describe 'User Emails', type: :request do
  let(:user) { create(:user) }
  let(:other_user) { create(:user) }
  let(:headers) { auth_headers(user)[0] }

  let(:valid_email_attributes) do
    {
      email: 'newemail@example.com',
      verified: false
    }
  end

  let(:invalid_email_attributes) do
    {
      email: '',  # Empty email should be invalid
      verified: false
    }
  end

  path '/users/{user_id}/emails' do
    parameter name: 'user_id', in: :path, type: :string, description: 'User ID'

    get('List User Emails') do
      tags 'User Emails'
      description 'Get all email addresses for a user'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'successful') do
        schema type: :object,
               properties: {
                 data: {
                   type: :array,
                   items: {
                     type: :object,
                     properties: {
                       id: { type: :string },
                       type: { type: :string },
                       attributes: {
                         type: :object,
                         properties: {
                           email: { type: :string },
                           userId: { type: :string },
                           createdAt: { type: :string, format: :datetime },
                           updatedAt: { type: :string, format: :datetime }
                         }
                       }
                     }
                   }
                 }
               }

        let(:user_id) { user.id }
        let(:Authorization) { headers['Authorization'] }

        before do
          # Create some additional emails for the user
          create(:user_email, user: user, email: 'secondary@example.com')
          create(:user_email, user: user, email: 'tertiary@example.com', verified: true)
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['data']).to be_an(Array)
          expect(data['data'].size).to eq(2) # Only the 2 additional emails, not the primary
        end
      end

      response(200, 'returns empty array when accessing other user emails') do
        let(:user_id) { other_user.id }
        let(:Authorization) { headers['Authorization'] }

        run_test! do |response|
          data = JSON.parse(response.body)
          # CanCanCan filters out emails the user cannot see
          expect(data['data']).to eq([])
        end
      end

      response(401, 'unauthorized') do
        let(:user_id) { user.id }
        let(:Authorization) { 'Bearer invalid_token' }
        run_test!
      end
    end

    post('Create User Email') do
      tags 'User Emails'
      description 'Add a new email address for a user'
      security [ { bearerAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'

      parameter name: :email_data, in: :body, schema: {
        type: :object,
        properties: {
          email: { type: :string, format: :email },
          verified: { type: :boolean }
        },
        required: [ 'email' ]
      }

      response(201, 'email created') do
        schema type: :object,
               properties: {
                 data: {
                   type: :object,
                   properties: {
                     id: { type: :string },
                     type: { type: :string },
                     attributes: {
                       type: :object,
                       properties: {
                         email: { type: :string },
                         userId: { type: :string },
                         createdAt: { type: :string, format: :datetime },
                         updatedAt: { type: :string, format: :datetime }
                       }
                     }
                   }
                 }
               }

        let(:user_id) { user.id }
        let(:Authorization) { headers['Authorization'] }
        let(:email_data) { valid_email_attributes }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['data']['attributes']['email']).to eq('newemail@example.com')
        end
      end

      response(422, 'invalid request') do
        let(:user_id) { user.id }
        let(:Authorization) { headers['Authorization'] }
        let(:email_data) { invalid_email_attributes }
        run_test!
      end

      response(201, 'creates email for current user regardless of URL user_id') do
        let(:user_id) { other_user.id }
        let(:Authorization) { headers['Authorization'] }
        let(:email_data) { valid_email_attributes }

        run_test! do |response|
          data = JSON.parse(response.body)
          # The email is created for the current user, not other_user
          created_email = UserEmail.find(data['data']['id'])
          expect(created_email.user_id).to eq(user.id)
        end
      end
    end
  end

  path '/users/{user_id}/emails/{id}/promote' do
    parameter name: 'user_id', in: :path, type: :string, description: 'User ID'
    parameter name: 'id', in: :path, type: :string, description: 'Email ID'

    put('Promote Email to Primary') do
      tags 'User Emails'
      description 'Promote a secondary email address to be the primary email (updates user.email)'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'successful') do
        schema type: :object,
               properties: {
                 data: {
                   type: :object,
                   properties: {
                     id: { type: :string },
                     type: { type: :string },
                     attributes: {
                       type: :object,
                       properties: {
                         email: { type: :string },
                         name: { type: :string },
                         lastName: { type: :string },
                         onboardingCompleted: { type: :boolean }
                       }
                     }
                   }
                 }
               }

        let(:secondary_email) { create(:user_email, user: user, email: 'secondary@example.com', verified: true) }
        let(:user_id) { user.id }
        let(:id) { secondary_email.id }
        let(:Authorization) { headers['Authorization'] }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['data']['attributes']['email']).to eq('secondary@example.com')

          # Verify the user's primary email was updated
          user.reload
          expect(user.email).to eq('secondary@example.com')
        end
      end

      response(200, 'successful even if email is not verified') do
        let(:unverified_email) { create(:user_email, user: user, email: 'unverified@example.com', verified: false) }
        let(:user_id) { user.id }
        let(:id) { unverified_email.id }
        let(:Authorization) { headers['Authorization'] }

        run_test! do |response|
          # The controller doesn't validate verification status
          data = JSON.parse(response.body)
          expect(data['data']['attributes']['email']).to eq('unverified@example.com')
        end
      end

      response(403, 'forbidden when promoting email for other user') do
        let(:other_email) { create(:user_email, user: other_user, email: 'other@example.com') }
        let(:user_id) { other_user.id }
        let(:id) { other_email.id }
        let(:Authorization) { headers['Authorization'] }
        run_test!
      end

      response(404, 'not found when email does not exist') do
        let(:user_id) { user.id }
        let(:id) { 'non-existent-id' }
        let(:Authorization) { headers['Authorization'] }
        run_test!
      end
    end
  end

  path '/user_emails/{id}' do
    parameter name: 'id', in: :path, type: :string, description: 'Email ID'

    delete('Delete User Email') do
      tags 'User Emails'
      description 'Delete an email address'
      security [ { bearerAuth: [] } ]

      response(204, 'successful') do
        let(:secondary_email) { create(:user_email, user: user, email: 'tobedeleted@example.com') }
        let(:id) { secondary_email.id }
        let(:Authorization) { headers['Authorization'] }

        run_test! do
          expect(UserEmail.find_by(id: secondary_email.id)).to be_nil
        end
      end

      # Note: Primary email (user.email) is not in user_emails table, so we can't delete it through this endpoint

      response(403, 'forbidden when deleting other user email') do
        let(:other_email) { create(:user_email, user: other_user) }
        let(:id) { other_email.id }
        let(:Authorization) { headers['Authorization'] }
        run_test!
      end
    end
  end

  path '/user-emails/{id}' do
    parameter name: 'id', in: :path, type: :string, description: 'Email ID'

    get('Show User Email') do
      tags 'User Emails'
      description 'Get details of a specific email address'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'successful') do
        schema type: :object,
               properties: {
                 data: {
                   type: :object,
                   properties: {
                     id: { type: :string },
                     type: { type: :string },
                     attributes: {
                       type: :object,
                       properties: {
                         email: { type: :string },
                         userId: { type: :string },
                         createdAt: { type: :string, format: :datetime },
                         updatedAt: { type: :string, format: :datetime }
                       }
                     }
                   }
                 }
               }

        let(:user_email) { create(:user_email, user: user, email: 'show@example.com') }
        let(:id) { user_email.id }
        let(:Authorization) { headers['Authorization'] }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['data']['id']).to eq(user_email.id)
          expect(data['data']['attributes']['email']).to eq('show@example.com')
          expect(data['data']['attributes']['userId']).to eq(user.id)
        end
      end

      response(403, 'forbidden when accessing other user email') do
        let(:other_email) { create(:user_email, user: other_user) }
        let(:id) { other_email.id }
        let(:Authorization) { headers['Authorization'] }
        run_test!
      end

      response(404, 'not found') do
        let(:id) { 'non-existent-id' }
        let(:Authorization) { headers['Authorization'] }
        run_test!
      end
    end
  end

  describe 'email management scenarios' do
    it 'prevents duplicate emails for the same user' do
      existing_email = create(:user_email, user: user, email: 'duplicate@example.com')

      post "/users/#{user.id}/emails", params: {
        email: 'duplicate@example.com',
        verified: false
      }, headers: headers

      expect(response).to have_http_status(422)
      expect(JSON.parse(response.body)['errors']).to include(/already been taken/)
    end

    it 'prevents the same email for different users due to unique constraint' do
      create(:user_email, user: other_user, email: 'shared@example.com')

      post "/users/#{user.id}/emails", params: {
        email: 'shared@example.com',
        verified: false
      }, headers: headers

      expect(response).to have_http_status(422)
      expect(JSON.parse(response.body)['errors']).to include(/already been taken/)
    end

    it 'allows deletion of secondary emails' do
      # Create a secondary email
      secondary = create(:user_email, user: user, email: 'secondary@example.com')

      expect {
        delete "/user_emails/#{secondary.id}", headers: headers
      }.to change(user.user_emails, :count).by(-1)

      expect(response).to have_http_status(204)
    end
  end
end
