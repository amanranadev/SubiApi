require 'rails_helper'
require 'swagger_helper'

RSpec.describe 'Transaction Task Comments API', type: :request do
  let(:user) { create(:user) }
  let(:transaction) { create(:transaction, user: user) }
  let(:transaction_task) { create(:transaction_task, parent_transaction: transaction) }
  let(:comment) do
    TransactionTaskComment.create!(
      transaction_task: transaction_task,
      user: user,
      content: 'Initial comment'
    )
  end
  let(:Authorization) { auth_headers(user)[0]['Authorization'] }

  path '/transaction_tasks/{transaction_task_id}/comments' do
    parameter name: :transaction_task_id, in: :path, type: :string, description: 'Transaction task'

    get('List Task Comments') do
      tags 'Task Comments'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'successful') do
        schema type: :array, items: { '$ref' => '#/components/schemas/TaskComment' }
        let(:transaction_task_id) { transaction_task.id }

        before { comment }

        run_test!
      end

      response(401, 'unauthorized') do
        let(:Authorization) { 'Bearer invalid_token' }
        let(:transaction_task_id) { transaction_task.id }
        run_test!
      end
    end

    post('Create Task Comments') do
      tags 'Task Comments'
      security [ { bearerAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'

      parameter name: :comment_payload, in: :body, schema: {
        '$ref' => '#/components/schemas/TaskCommentRequest'
      }

      response(201, 'created') do
        schema '$ref' => '#/components/schemas/TaskComment'
        let(:transaction_task_id) { transaction_task.id }
        let(:comment_payload) do
          { content: 'Created from spec' }
        end

        run_test!
      end

      response(401, 'unauthorized') do
        let(:Authorization) { 'Bearer invalid_token' }
        let(:transaction_task_id) { transaction_task.id }
        let(:comment_payload) { { content: 'x' } }
        run_test!
      end

      response(422, 'unprocessable entity') do
        let(:transaction_task_id) { transaction_task.id }
        let(:comment_payload) { { content: '' } }
        run_test!
      end
    end
  end

  path '/transaction_tasks/{transaction_task_id}/comments/{id}' do
    parameter name: :transaction_task_id, in: :path, type: :string, description: 'Transaction task'
    parameter name: :id, in: :path, type: :string, description: 'Id'

    put('Update Task Comments') do
      tags 'Task Comments'
      security [ { bearerAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'

      parameter name: :comment_payload, in: :body, schema: {
        '$ref' => '#/components/schemas/TaskCommentRequest'
      }

      response(200, 'successful') do
        schema '$ref' => '#/components/schemas/TaskComment'
        let(:transaction_task_id) { transaction_task.id }
        let(:id) { comment.id }
        let(:comment_payload) { { content: 'Updated via put' } }
        run_test!
      end

      response(401, 'unauthorized') do
        let(:Authorization) { 'Bearer invalid_token' }
        let(:transaction_task_id) { transaction_task.id }
        let(:id) { comment.id }
        let(:comment_payload) { { content: 'Updated via put' } }
        run_test!
      end

      response(403, 'forbidden') do
        let(:transaction_task_id) { transaction_task.id }
        let(:id) { TransactionTaskComment.create!(transaction_task: transaction_task, user: create(:user), content: 'Other user').id }
        let(:comment_payload) { { content: 'Updated via put' } }
        run_test!
      end

      response(404, 'not found') do
        let(:transaction_task_id) { transaction_task.id }
        let(:id) { '00000000-0000-0000-0000-000000000000' }
        let(:comment_payload) { { content: 'Updated via put' } }
        run_test!
      end

      response(422, 'unprocessable entity') do
        let(:transaction_task_id) { transaction_task.id }
        let(:id) { comment.id }
        let(:comment_payload) { { content: '' } }
        run_test!
      end
    end

    patch('Update Task Comments') do
      tags 'Task Comments'
      security [ { bearerAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'

      parameter name: :comment_payload, in: :body, schema: {
        '$ref' => '#/components/schemas/TaskCommentRequest'
      }

      response(200, 'successful') do
        schema '$ref' => '#/components/schemas/TaskComment'
        let(:transaction_task_id) { transaction_task.id }
        let(:id) { comment.id }
        let(:comment_payload) { { content: 'Updated via patch' } }
        run_test!
      end

      response(401, 'unauthorized') do
        let(:Authorization) { 'Bearer invalid_token' }
        let(:transaction_task_id) { transaction_task.id }
        let(:id) { comment.id }
        let(:comment_payload) { { content: 'Updated via patch' } }
        run_test!
      end

      response(403, 'forbidden') do
        let(:transaction_task_id) { transaction_task.id }
        let(:id) { TransactionTaskComment.create!(transaction_task: transaction_task, user: create(:user), content: 'Other user').id }
        let(:comment_payload) { { content: 'Updated via patch' } }
        run_test!
      end

      response(404, 'not found') do
        let(:transaction_task_id) { transaction_task.id }
        let(:id) { '00000000-0000-0000-0000-000000000000' }
        let(:comment_payload) { { content: 'Updated via patch' } }
        run_test!
      end

      response(422, 'unprocessable entity') do
        let(:transaction_task_id) { transaction_task.id }
        let(:id) { comment.id }
        let(:comment_payload) { { content: '' } }
        run_test!
      end
    end
  end
end
