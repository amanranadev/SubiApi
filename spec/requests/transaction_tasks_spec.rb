require 'rails_helper'
require 'swagger_helper'

RSpec.describe 'TransactionTasks', type: :request do
  let(:user) { create(:user) }
  let(:transaction) { create(:transaction, user: user) }
  let(:transaction_task) { create(:transaction_task, parent_transaction: transaction) }
  let(:headers) { auth_headers(user)[0] }
  let(:valid_attributes) do
    {
      due_date: 1.week.from_now,
      transaction_id: transaction.id,
      name: 'Test Task',
      completed: false,
      description: 'Test Description',
      information: 'Test Information',
      transaction_task_type: 'TASK',
      status: 'ON_TRACK'
    }
  end
  let(:invalid_attributes) do
    {
      due_date: nil,
      transaction_id: transaction.id
    }
  end

  path '/transaction_tasks' do
    get('List Transaction Tasks') do
      tags 'Transaction Tasks'
      description 'Get all transaction tasks for the authenticated user'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'successful') do
        schema '$ref' => '#/components/schemas/TransactionTaskListResponse'

        let(:Authorization) { auth_headers(user)[0]['Authorization'] }

        before do
          create_list(:transaction_task, 3, parent_transaction: transaction)
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['data'].size).to eq(3)
          expect(data['success']).to be true
        end
      end

      response(401, 'unauthorized') do
        let(:Authorization) { 'Bearer invalid_token' }
        run_test!
      end
    end

    post('Create Transaction Task') do
      tags 'Transaction Tasks'
      description 'Create a new transaction task'
      security [ { bearerAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'

      parameter name: :task_data, in: :body, schema: {
        type: :object,
        properties: {
          due_date: { type: :string, format: 'date-time' },
          completed: { type: :boolean, example: false },
          transaction_id: { type: :string },
          name: { type: :string, example: 'Review Contract' },
          description: { type: :string, example: 'Review purchase agreement terms' },
          information: { type: :string, example: 'Check closing date and financing terms' },
          transaction_task_type: { type: :string, enum: [ 'TASK', 'FORM' ] },
          status: { type: :string, enum: [ 'PAST_DUE', 'ON_TRACK', 'COMING_UP', 'COMPLETED' ] }
        },
        required: [ 'due_date', 'transaction_id', 'name' ]
      }

      response(201, 'task created') do
        schema '$ref' => '#/components/schemas/TransactionTask'
        let(:Authorization) { auth_headers(user)[0]['Authorization'] }
        let(:task_data) do
          {
            due_date: 1.week.from_now,
            transaction_id: transaction.id,
            name: 'Test Task',
            completed: false,
            description: 'Test Description',
            information: 'Test Information',
            transaction_task_type: 'TASK',
            status: 'ON_TRACK'
          }
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['name']).to eq('Test Task')
        end
      end

      response(422, 'invalid request') do
        let(:Authorization) { auth_headers(user)[0]['Authorization'] }
        let(:task_data) { { due_date: nil, transaction_id: transaction.id } }
        run_test!
      end
    end
  end

  path '/transaction_tasks/{id}' do
    parameter name: 'id', in: :path, type: :string, description: 'Transaction Task ID'

    get('Show Transaction Task') do
      tags 'Transaction Tasks'
      description 'Get a specific transaction task'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'successful') do
        schema '$ref' => '#/components/schemas/TransactionTask'

        let(:id) { transaction_task.id }
        let(:Authorization) { auth_headers(user)[0]['Authorization'] }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to eq(transaction_task.id)
        end
      end

      response(404, 'not found') do
        let(:id) { '999999' }
        let(:Authorization) { auth_headers(user)[0]['Authorization'] }
        run_test!
      end
    end

    put('Update Transaction Task') do
      tags 'Transaction Tasks'
      description 'Update a transaction task'
      security [ { bearerAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'

      parameter name: :task_data, in: :body, schema: {
        type: :object,
        properties: {
          due_date: { type: :string, format: 'date-time' },
          name: { type: :string },
          description: { type: :string },
          information: { type: :string },
          status: { type: :string, enum: [ 'PAST_DUE', 'ON_TRACK', 'COMING_UP', 'COMPLETED' ] },
          completed: { type: :boolean }
        }
      }

      response(200, 'successful') do
        schema '$ref' => '#/components/schemas/TransactionTask'
        let(:id) { transaction_task.id }
        let(:Authorization) { auth_headers(user)[0]['Authorization'] }
        let(:task_data) { { name: 'Updated Task Name' } }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['name']).to eq('Updated Task Name')
        end
      end
    end

    delete('Delete Transaction Task') do
      tags 'Transaction Tasks'
      description 'Delete a transaction task'
      security [ { bearerAuth: [] } ]

      response(204, 'no content') do
        let(:id) { transaction_task.id }
        let(:Authorization) { auth_headers(user)[0]['Authorization'] }
        run_test!
      end
    end
  end

  path '/transaction_tasks/{id}/complete' do
    parameter name: 'id', in: :path, type: :string, description: 'Transaction Task ID'

    patch('Complete Transaction Task') do
      tags 'Transaction Tasks'
      description 'Mark a transaction task as completed'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'task completed') do
        schema '$ref' => '#/components/schemas/TransactionTask'

        let(:id) { transaction_task.id }
        let(:Authorization) { auth_headers(user)[0]['Authorization'] }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['completed']).to be true
        end
      end

      response(401, 'unauthorized') do
        let(:id) { transaction_task.id }
        let(:Authorization) { 'Bearer invalid_token' }
        run_test!
      end

      response(404, 'not found') do
        let(:id) { '999999' }
        let(:Authorization) { auth_headers(user)[0]['Authorization'] }
        run_test!
      end
    end
  end

  describe 'GET /transaction_tasks/:id' do
    it 'returns the requested transaction task' do
      get "/transaction_tasks/#{transaction_task.id}", headers: headers
      expect(response).to have_http_status(200)
      expect(json['id']).to eq(transaction_task.id)
    end

    it 'returns unauthorized without valid token' do
      get "/transaction_tasks/#{transaction_task.id}"
      expect(response).to have_http_status(401)
    end

    it 'returns not found for a task belonging to another user' do
      other_user = create(:user)
      other_transaction = create(:transaction, user: other_user)
      other_task = create(:transaction_task, parent_transaction: other_transaction)

      get "/transaction_tasks/#{other_task.id}", headers: headers
      expect(response).to have_http_status(404)
    end
  end

  describe 'POST /transaction_tasks' do
    context 'with valid parameters' do
      it 'creates a new transaction task' do
        expect {
          post '/transaction_tasks', params: valid_attributes, headers: headers
        }.to change(TransactionTask, :count).by(1)

        expect(response).to have_http_status(201)
        expect(json['name']).to eq('Test Task')
      end
    end

    context 'with invalid parameters' do
      it 'does not create a new transaction task' do
        expect {
          post '/transaction_tasks', params: invalid_attributes, headers: headers
        }.to change(TransactionTask, :count).by(0)

        expect(response).to have_http_status(422)
        expect(json).to have_key('errors')
      end
    end

    it 'returns unauthorized without valid token' do
      post '/transaction_tasks', params: valid_attributes
      expect(response).to have_http_status(401)
    end
  end

  describe 'PUT /transaction_tasks/:id' do
    let(:new_attributes) do
      {
        name: 'Updated Task Name',
        description: 'Updated Description'
      }
    end

    it 'updates the requested transaction task' do
      put "/transaction_tasks/#{transaction_task.id}", params: new_attributes, headers: headers
      transaction_task.reload

      expect(response).to have_http_status(200)
      expect(transaction_task.name).to eq('Updated Task Name')
      expect(transaction_task.description).to eq('Updated Description')
    end

    it 'returns unprocessable entity for invalid updates' do
      put "/transaction_tasks/#{transaction_task.id}", params: { due_date: nil }, headers: headers

      expect(response).to have_http_status(422)
      expect(json).to have_key('errors')
    end

    it 'returns unauthorized without valid token' do
      put "/transaction_tasks/#{transaction_task.id}", params: new_attributes
      expect(response).to have_http_status(401)
    end

    it 'returns not found for a task belonging to another user' do
      other_user = create(:user)
      other_transaction = create(:transaction, user: other_user)
      other_task = create(:transaction_task, parent_transaction: other_transaction)

      put "/transaction_tasks/#{other_task.id}", params: new_attributes, headers: headers
      expect(response).to have_http_status(404)
    end
  end

  describe 'DELETE /transaction_tasks/:id' do
    it 'destroys the requested transaction task' do
      task_to_delete = create(:transaction_task, parent_transaction: transaction)

      expect {
        delete "/transaction_tasks/#{task_to_delete.id}", headers: headers
      }.to change(TransactionTask, :count).by(-1)

      expect(response).to have_http_status(204)
    end

    it 'returns unauthorized without valid token' do
      delete "/transaction_tasks/#{transaction_task.id}"
      expect(response).to have_http_status(401)
    end

    it 'returns not found for a task belonging to another user' do
      other_user = create(:user)
      other_transaction = create(:transaction, user: other_user)
      other_task = create(:transaction_task, parent_transaction: other_transaction)

      delete "/transaction_tasks/#{other_task.id}", headers: headers
      expect(response).to have_http_status(404)
    end
  end

  describe 'PATCH /transaction_tasks/:id/complete' do
    it 'marks the task as completed' do
      patch "/transaction_tasks/#{transaction_task.id}/complete", headers: headers
      transaction_task.reload

      expect(response).to have_http_status(200)
      expect(transaction_task.completed).to be true
    end

    it 'returns unauthorized without valid token' do
      patch "/transaction_tasks/#{transaction_task.id}/complete"
      expect(response).to have_http_status(401)
    end

    it 'returns not found for a task belonging to another user' do
      other_user = create(:user)
      other_transaction = create(:transaction, user: other_user)
      other_task = create(:transaction_task, parent_transaction: other_transaction)

      patch "/transaction_tasks/#{other_task.id}/complete", headers: headers
      expect(response).to have_http_status(404)
    end
  end
end
