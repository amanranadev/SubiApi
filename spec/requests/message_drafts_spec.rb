require 'rails_helper'
require 'swagger_helper'

RSpec.describe 'Message Drafts', type: :request do
  let(:user) { create(:user) }
  let(:Authorization) { auth_headers(user)[0]['Authorization'] }
  let!(:message_draft) do
    MessageDraft.create!(
      user: user,
      recipient_name: 'Jane Buyer',
      recipient_email: 'jane@example.com',
      message_type: 'email',
      subject: 'Hello',
      body: 'Test message body',
      status: 'pending'
    )
  end

  path '/message_drafts' do
    get('List Message Drafts') do
      tags 'Message Drafts'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'successful') do
        schema type: :array, items: { '$ref' => '#/components/schemas/MessageDraft' }
        run_test!
      end

      response(401, 'unauthorized') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:Authorization) { 'Bearer invalid_token' }
        run_test!
      end
    end
  end

  path '/message_drafts/{id}' do
    parameter name: :id, in: :path, type: :string, description: 'Message Draft ID'

    get('Get Message Draft') do
      tags 'Message Drafts'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'successful') do
        schema '$ref' => '#/components/schemas/MessageDraft'
        let(:id) { message_draft.id }
        run_test!
      end

      response(401, 'unauthorized') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:Authorization) { 'Bearer invalid_token' }
        let(:id) { message_draft.id }
        run_test!
      end

      response(404, 'not found') do
        let(:id) { '00000000-0000-0000-0000-000000000000' }
        run_test!
      end
    end

    delete('Delete Message Draft') do
      tags 'Message Drafts'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'successful') do
        schema '$ref' => '#/components/schemas/MessageDraftActionResponse'
        let(:id) { message_draft.id }
        run_test!
      end

      response(401, 'unauthorized') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:Authorization) { 'Bearer invalid_token' }
        let(:id) { message_draft.id }
        run_test!
      end

      response(404, 'not found') do
        let(:id) { '00000000-0000-0000-0000-000000000000' }
        run_test!
      end
    end
  end

  path '/message_drafts/{id}/send_message' do
    parameter name: :id, in: :path, type: :string, description: 'Message Draft ID'

    post('Send Message Draft') do
      tags 'Message Drafts'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'successful') do
        schema '$ref' => '#/components/schemas/MessageDraftActionResponse'
        let(:id) { message_draft.id }
        run_test!
      end

      response(401, 'unauthorized') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:Authorization) { 'Bearer invalid_token' }
        let(:id) { message_draft.id }
        run_test!
      end

      response(404, 'not found') do
        let(:id) { '00000000-0000-0000-0000-000000000000' }
        run_test!
      end

      response(422, 'unprocessable entity') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:id) do
          MessageDraft.create!(
            user: user,
            recipient_name: 'Expired Draft',
            recipient_email: 'expired@example.com',
            message_type: 'email',
            body: 'Old body',
            status: 'pending',
            expires_at: 1.hour.ago
          ).id
        end
        run_test!
      end

      response(500, 'internal server error') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:id) { message_draft.id }
        run_test!
      end
    end
  end
end
