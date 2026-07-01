require 'rails_helper'
require 'swagger_helper'

RSpec.describe 'User Chats', type: :request do
  let(:user) { create(:user) }
  let(:Authorization) { auth_headers(user)[0]['Authorization'] }
  let!(:user_chat) do
    UserChat.create!(
      user: user,
      title: 'Chat 1',
      status: 'active',
      messages: []
    )
  end

  path '/user_chats' do
    get('List AI Chat') do
      tags 'AI Chat'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'successful') do
        schema type: :object,
               required: [ 'user_chats' ],
               properties: {
                 user_chats: {
                   type: :array,
                   items: { '$ref' => '#/components/schemas/UserChat' }
                 }
               }
        run_test!
      end

      response(401, 'unauthorized') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:Authorization) { 'Bearer invalid_token' }
        run_test!
      end
    end

    post('Create AI Chat') do
      tags 'AI Chat'
      security [ { bearerAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'

      parameter name: :chat_payload, in: :body, schema: {
        '$ref' => '#/components/schemas/CreateChatRequest'
      }

      response(201, 'created') do
        schema '$ref' => '#/components/schemas/UserChat'
        let(:chat_payload) { { title: 'New Chat', initial_message: 'Hello', status: 'active' } }
        run_test!
      end

      response(401, 'unauthorized') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:Authorization) { 'Bearer invalid_token' }
        let(:chat_payload) { { title: 'New Chat', status: 'active' } }
        run_test!
      end

      response(422, 'unprocessable entity') do
        schema '$ref' => '#/components/schemas/ValidationErrorResponse'
        let(:chat_payload) { { title: '', status: 'active' } }
        run_test!
      end
    end
  end

  path '/user_chats/{id}' do
    parameter name: :id, in: :path, type: :string, description: 'Chat ID'

    get('Get AI Chat') do
      tags 'AI Chat'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'successful') do
        schema '$ref' => '#/components/schemas/UserChat'
        let(:id) { user_chat.id }
        run_test!
      end

      response(401, 'unauthorized') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:Authorization) { 'Bearer invalid_token' }
        let(:id) { user_chat.id }
        run_test!
      end

      response(404, 'not found') do
        let(:id) { '00000000-0000-0000-0000-000000000000' }
        run_test!
      end
    end

    patch('Update AI Chat') do
      tags 'AI Chat'
      security [ { bearerAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'

      parameter name: :chat_payload, in: :body, schema: {
        '$ref' => '#/components/schemas/UpdateChatRequest'
      }

      response(200, 'successful') do
        schema '$ref' => '#/components/schemas/UserChat'
        let(:id) { user_chat.id }
        let(:chat_payload) { { title: 'Updated Chat' } }
        run_test!
      end

      response(401, 'unauthorized') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:Authorization) { 'Bearer invalid_token' }
        let(:id) { user_chat.id }
        let(:chat_payload) { { title: 'Updated Chat' } }
        run_test!
      end

      response(404, 'not found') do
        let(:id) { '00000000-0000-0000-0000-000000000000' }
        let(:chat_payload) { { title: 'Updated Chat' } }
        run_test!
      end

      response(422, 'unprocessable entity') do
        schema '$ref' => '#/components/schemas/ValidationErrorResponse'
        let(:id) { user_chat.id }
        let(:chat_payload) { { title: '' } }
        run_test!
      end
    end

    put('Update AI Chat') do
      tags 'AI Chat'
      security [ { bearerAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'

      parameter name: :chat_payload, in: :body, schema: {
        '$ref' => '#/components/schemas/UpdateChatRequest'
      }

      response(200, 'successful') do
        schema '$ref' => '#/components/schemas/UserChat'
        let(:id) { user_chat.id }
        let(:chat_payload) { { title: 'Updated Chat' } }
        run_test!
      end

      response(401, 'unauthorized') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:Authorization) { 'Bearer invalid_token' }
        let(:id) { user_chat.id }
        let(:chat_payload) { { title: 'Updated Chat' } }
        run_test!
      end

      response(404, 'not found') do
        let(:id) { '00000000-0000-0000-0000-000000000000' }
        let(:chat_payload) { { title: 'Updated Chat' } }
        run_test!
      end

      response(422, 'unprocessable entity') do
        schema '$ref' => '#/components/schemas/ValidationErrorResponse'
        let(:id) { user_chat.id }
        let(:chat_payload) { { title: '' } }
        run_test!
      end
    end

    delete('Delete AI Chat') do
      tags 'AI Chat'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'successful') do
        schema type: :object,
               required: [ 'message' ],
               properties: {
                 message: { type: :string }
               }
        let(:id) { user_chat.id }
        run_test!
      end

      response(401, 'unauthorized') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:Authorization) { 'Bearer invalid_token' }
        let(:id) { user_chat.id }
        run_test!
      end

      response(404, 'not found') do
        let(:id) { '00000000-0000-0000-0000-000000000000' }
        run_test!
      end
    end
  end

  path '/user_chats/{id}/messages' do
    parameter name: :id, in: :path, type: :string, description: 'Chat ID'

    post('Send Message') do
      tags 'AI Chat'
      security [ { bearerAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'

      parameter name: :message_payload, in: :body, schema: {
        '$ref' => '#/components/schemas/SendChatMessageRequest'
      }

      response(200, 'successful') do
        schema '$ref' => '#/components/schemas/SendChatMessageResponse'
        let(:id) { user_chat.id }
        let(:message_payload) { { message: 'Hello AI' } }
        run_test!
      end

      response(400, 'bad request') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:id) { user_chat.id }
        let(:message_payload) { { message: '' } }
        run_test!
      end

      response(401, 'unauthorized') do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:Authorization) { 'Bearer invalid_token' }
        let(:id) { user_chat.id }
        let(:message_payload) { { message: 'Hello AI' } }
        run_test!
      end

      response(404, 'not found') do
        let(:id) { '00000000-0000-0000-0000-000000000000' }
        let(:message_payload) { { message: 'Hello AI' } }
        run_test!
      end
    end
  end
end
