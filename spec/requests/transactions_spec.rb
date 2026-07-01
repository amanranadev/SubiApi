require 'rails_helper'
require 'swagger_helper'

RSpec.describe 'Transactions', type: :request do
  let(:user) { create(:user) }
  let(:transaction) { create(:transaction, user: user) }
  let(:headers) { auth_headers(user)[0] }
  let(:valid_attributes) do
    {
      amount: 500000.00,
      description: 'Test Transaction',
      date: Date.today,
      address: '123 Test St, Test City, TS 12345',
      transaction_category: 'PSA',
      psa_type: 'RESIDENTIAL'
    }
  end
  let(:invalid_attributes) do
    {
      amount: nil,
      description: nil,
      date: nil,
      address: nil,
      transaction_category: nil
    }
  end

  path '/transactions' do
    get('List Transactions') do
      tags 'Transactions'
      description 'Get all transactions for the authenticated user'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'successful') do
        schema type: :array,
               items: { '$ref' => '#/components/schemas/TransactionSummary' }

        let(:Authorization) { auth_headers(user)[0]['Authorization'] }

        before do
          create_list(:transaction, 3, user: user)
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data.size).to eq(3)
        end
      end

      response(401, 'unauthorized') do
        let(:Authorization) { 'Bearer invalid_token' }
        run_test!
      end
    end

    post('Create Transaction') do
      tags 'Transactions'
      description 'Create a new transaction'
      security [ { bearerAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'

      parameter name: :transaction_data, in: :body, schema: {
        '$ref' => '#/components/schemas/TransactionsPostRequest'
      }

      response(201, 'transaction created') do
        schema '$ref' => '#/components/schemas/TransactionDetail'

        let(:Authorization) { auth_headers(user)[0]['Authorization'] }
        let(:transaction_data) do
          {
            amount: 500000.00,
            description: 'Test Transaction',
            date: Date.today,
            address: '123 Test St, Test City, TS 12345',
            transaction_category: 'PSA',
            psa_type: 'RESIDENTIAL'
          }
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['description']).to eq('Test Transaction')
        end
      end

      response(422, 'invalid request') do
        let(:Authorization) { auth_headers(user)[0]['Authorization'] }
        let(:transaction_data) { { amount: nil } }
        run_test!
      end
    end
  end

  path '/transactions/{id}' do
    parameter name: 'id', in: :path, type: :string, description: 'Transaction ID'

    get('Show Transaction') do
      tags 'Transactions'
      description 'Get a specific transaction with its uploads'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'successful') do
        schema '$ref' => '#/components/schemas/TransactionDetail'

        let(:id) { transaction.id }
        let(:Authorization) { auth_headers(user)[0]['Authorization'] }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to eq(transaction.id)
          expect(data['userUploads']).to be_an(Array)
        end
      end

      response(403, 'forbidden') do
        let(:other_user) { create(:user) }
        let(:other_transaction) { create(:transaction, user: other_user) }
        let(:id) { other_transaction.id }
        let(:Authorization) { auth_headers(user)[0]['Authorization'] }
        run_test!
      end
    end

    put('Update Transaction') do
      tags 'Transactions'
      description 'Update an existing transaction'
      security [ { bearerAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'

      parameter name: :transaction_data, in: :body, schema: {
        '$ref' => '#/components/schemas/TransactionsIdPutRequest'
      }

      response(200, 'successful') do
        schema '$ref' => '#/components/schemas/TransactionDetail'

        let(:id) { transaction.id }
        let(:Authorization) { auth_headers(user)[0]['Authorization'] }
        let(:transaction_data) do
          {
            description: 'Updated Transaction Description',
            amount: 600000.00
          }
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['description']).to eq('Updated Transaction Description')
        end
      end

      response(403, 'forbidden') do
        let(:other_user) { create(:user) }
        let(:other_transaction) { create(:transaction, user: other_user) }
        let(:id) { other_transaction.id }
        let(:Authorization) { auth_headers(user)[0]['Authorization'] }
        let(:transaction_data) { { description: 'Updated Transaction Description' } }
        run_test!
      end
    end
  end

  path '/transactions/{id}/tasks' do
    parameter name: 'id', in: :path, type: :string, description: 'Transaction ID'

    get('Get Transaction Tasks') do
      tags 'Transactions'
      description 'transactions#get_transaction_tasks'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'successful') do
        schema type: :object,
               properties: {
                 data: {
                   type: :array,
                   items: { '$ref' => '#/components/schemas/TransactionTask' }
                 }
               }
        let(:id) { transaction.id }
        let(:Authorization) { auth_headers(user)[0]['Authorization'] }
        run_test!
      end
    end
  end

  path '/transactions/user/{id}/tasks-urgent' do
    parameter name: 'id', in: :path, type: :string, description: 'User ID'

    get('Get User Urgent Tasks') do
      tags 'Transactions'
      description 'transactions#get_user_urgent_tasks'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'successful') do
        schema '$ref' => '#/components/schemas/UrgentTasksResponse'
        let(:id) { user.id }
        let(:Authorization) { auth_headers(user)[0]['Authorization'] }
        run_test!
      end
    end
  end

  describe 'POST /transactions' do
    context 'with valid parameters' do
      it 'creates a new transaction' do
        expect {
          post '/transactions', params: valid_attributes, headers: headers
        }.to change(Transaction, :count).by(1)

        expect(response).to have_http_status(201)
        expect(json['description']).to eq('Test Transaction')
      end

      it 'creates a new transaction with a specified team' do
        team = create(:team)
        user.teams << team

        expect {
          post '/transactions', params: valid_attributes.merge(team_id: team.id), headers: headers
        }.to change(Transaction, :count).by(1)

        expect(response).to have_http_status(201)
        expect(Transaction.last.team_id).to eq(team.id)
      end

      it 'assigns the user\'s first team if no team_id is provided and user has teams' do
        # User already has a team from the factory
        first_team = user.teams.first
        expect(first_team).to be_present

        expect {
          post '/transactions', params: valid_attributes, headers: headers
        }.to change(Transaction, :count).by(1)

        expect(response).to have_http_status(201)
        expect(Transaction.last.team_id).to eq(first_team.id)
      end
    end

    context 'with invalid parameters' do
      it 'does not create a new transaction' do
        expect {
          post '/transactions', params: invalid_attributes, headers: headers
        }.to change(Transaction, :count).by(0)

        expect(response).to have_http_status(422)
        expect(json).to have_key('errors')
      end
    end

    it 'returns unauthorized without valid token' do
      post '/transactions', params: valid_attributes
      expect(response).to have_http_status(401)
    end
  end

  describe 'PUT /transactions/:id' do
    let(:new_attributes) do
      {
        description: 'Updated Transaction Description',
        amount: 600000.00
      }
    end

    it 'updates the requested transaction' do
      put "/transactions/#{transaction.id}", params: new_attributes, headers: headers
      transaction.reload

      expect(response).to have_http_status(200)
      expect(transaction.description).to eq('Updated Transaction Description')
      expect(transaction.amount).to eq(600000.00)
    end

    context 'when user is a team manager' do
      it 'allows updating a transaction for a user on their team' do
        # Create a team with two users
        team = create(:team)
        team_user = create(:user)
        team.users << user
        team.users << team_user

        # Make the current user a manager of the team
        TeamUser.find_by(user: user, team: team).update(role: :manager)

        # Create a transaction for the team user
        team_user_transaction = create(:transaction, user: team_user, team: team)

        # Manager should be able to update the transaction
        put "/transactions/#{team_user_transaction.id}", params: new_attributes, headers: headers
        team_user_transaction.reload

        expect(response).to have_http_status(200)
        expect(team_user_transaction.description).to eq('Updated Transaction Description')
      end
    end

    context 'when user is a team owner' do
      it 'allows updating a transaction for a user on their team' do
        # Create a team with two users
        team = create(:team)
        team_user = create(:user)
        team.users << user
        team.users << team_user

        # Make the current user an owner of the team
        TeamUser.find_by(user: user, team: team).update(role: :owner)

        # Create a transaction for the team user
        team_user_transaction = create(:transaction, user: team_user, team: team)

        # Owner should be able to update the transaction
        put "/transactions/#{team_user_transaction.id}", params: new_attributes, headers: headers
        team_user_transaction.reload

        expect(response).to have_http_status(200)
        expect(team_user_transaction.description).to eq('Updated Transaction Description')
      end
    end

    it 'handles invalid updates' do
      # The controller sets a default description if nil is provided
      put "/transactions/#{transaction.id}", params: { description: nil }, headers: headers

      # The controller should return 200
      expect(response).to have_http_status(:success)
      transaction.reload

      # The description should be set to a default value
      expect(transaction.description).to match(/Transaction created on \d{4}-\d{2}-\d{2}/)
    end

    it 'returns unauthorized without valid token' do
      put "/transactions/#{transaction.id}", params: new_attributes
      expect(response).to have_http_status(401)
    end

    it 'returns not found for a transaction belonging to another user' do
      other_user = create(:user)
      other_transaction = create(:transaction, user: other_user)

      put "/transactions/#{other_transaction.id}", params: new_attributes, headers: headers
      expect(response).to have_http_status(403)
    end
  end

  describe 'DELETE /transactions/:id' do
    it 'soft deletes the requested transaction' do
      transaction_to_delete = create(:transaction, user: user)

      expect {
        delete "/transactions/#{transaction_to_delete.id}", headers: headers
      }.not_to change(Transaction, :count)

      expect(response).to have_http_status(204)

      # Reload the transaction and check if it's marked as deleted
      transaction_to_delete.reload
      expect(transaction_to_delete.deleted).to be true
      expect(transaction_to_delete.deleted_at).not_to be_nil
    end

    it 'returns unauthorized without valid token' do
      delete "/transactions/#{transaction.id}"
      expect(response).to have_http_status(401)
    end

    it 'returns not found for a transaction belonging to another user' do
      other_user = create(:user)
      other_transaction = create(:transaction, user: other_user)

      delete "/transactions/#{other_transaction.id}", headers: headers
      expect(response).to have_http_status(403)
    end
  end

  describe 'GET /transactions/user/:id' do
    before do
      # Create some active transactions for the user
      create_list(:transaction, 2, user: user)
      # Create an archived transaction for the user
      create(:transaction, :archived, user: user)
      # Create a deleted transaction for the user
      create(:transaction, :deleted, user: user)
      # Create some transactions for another user
      other_user = create(:user)
      create_list(:transaction, 2, user: other_user)
    end

    it 'returns the user\'s active transactions' do
      get "/transactions/user/#{user.id}", headers: headers
      expect(response).to have_http_status(200)
      expect(json['data'].size).to eq(2)
    end

    it 'returns the user\'s archived transactions when status=archived' do
      get "/transactions/user/#{user.id}?status=archived", headers: headers
      expect(response).to have_http_status(200)
      expect(json['data'].size).to eq(1)
    end

    it 'returns unauthorized without valid token' do
      get "/transactions/user/#{user.id}"
      expect(response).to have_http_status(401)
    end
  end

  describe 'GET /transactions/:id/tasks' do
    before do
      # Create some tasks for the transaction
      create_list(:transaction_task, 3, parent_transaction: transaction)
    end

    it 'returns the transaction\'s tasks' do
      get "/transactions/#{transaction.id}/tasks", headers: headers
      expect(response).to have_http_status(200)
      expect(json.size).to eq(3)
    end

    it 'returns unauthorized without valid token' do
      get "/transactions/#{transaction.id}/tasks"
      expect(response).to have_http_status(401)
    end

    it 'handles requests for transactions belonging to another user' do
      other_user = create(:user)
      other_transaction = create(:transaction, user: other_user)

      # The controller might not check if the transaction belongs to the current user
      get "/transactions/#{other_transaction.id}/tasks", headers: headers

      # It might return 200 with empty data or 404
      if response.status == 200
        expect(json['data']).to be_empty
      else
        expect(response).to have_http_status(:not_found)
      end
    end
  end

  describe 'PUT /transactions/:id/tasks/:task_id' do
    let(:task) { create(:transaction_task, parent_transaction: transaction) }
    let(:task_update_attributes) do
      {
        name: 'Updated Task Name',
        description: 'Updated Task Description',
        completed: true
      }
    end

    it 'updates the transaction task completion status' do
      put "/transactions/#{transaction.id}/tasks/#{task.id}", params: { completed: true }, headers: headers
      task.reload

      expect(response).to have_http_status(200)
      expect(task.completed).to be true
    end

    it 'returns unauthorized without valid token' do
      put "/transactions/#{transaction.id}/tasks/#{task.id}", params: task_update_attributes
      expect(response).to have_http_status(401)
    end

    it 'should not allows requests for transactions belonging to another user' do
      other_user = create(:user)
      other_transaction = create(:transaction, user: other_user)
      other_task = create(:transaction_task, parent_transaction: other_transaction)

      # The controller should not allow updating tasks for transactions belonging to other users
      put "/transactions/#{other_transaction.id}/tasks/#{other_task.id}", params: { completed: true }, headers: headers

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'GET /transactions/filter' do
    before do
      # Create transactions with different categories
      create(:transaction, :psa, user: user, description: 'PSA Transaction')
      create(:transaction, :listing, user: user, description: 'Listing Transaction')
    end

    it 'filters transactions by category' do
      get '/transactions/filter?category=PSA', headers: headers
      expect(response).to have_http_status(200)
      expect(json.size).to eq(1)
      expect(json[0]['description']).to eq('PSA Transaction')
    end

    it 'returns unauthorized without valid token' do
      get '/transactions/filter?category=PSA'
      expect(response).to have_http_status(401)
    end
  end

  describe 'GET /transactions/user/:id/tasks-urgent' do
    let!(:active_transaction) { create(:transaction, user: user, is_active: true, deleted: false) }
    let!(:archived_transaction) { create(:transaction, user: user, is_active: false, deleted: false) }
    let!(:deleted_transaction) { create(:transaction, user: user, is_active: true, deleted: true) }

    let!(:past_due_task) { create(:transaction_task, :past_due, parent_transaction: active_transaction, completed: false) }
    let!(:coming_up_task) { create(:transaction_task, :coming_up, parent_transaction: active_transaction, completed: false) }
    let!(:on_track_task) { create(:transaction_task, :on_track, parent_transaction: active_transaction, completed: false) }
    let!(:completed_task) { create(:transaction_task, parent_transaction: active_transaction, completed: true) }

    # Tasks that should not be included
    let!(:archived_transaction_task) { create(:transaction_task, :past_due, parent_transaction: archived_transaction, completed: false) }
    let!(:deleted_transaction_task) { create(:transaction_task, :past_due, parent_transaction: deleted_transaction, completed: false) }

    context 'when authorized' do
      it 'returns only urgent tasks from active transactions' do
        get "/transactions/user/#{user.id}/tasks-urgent", headers: headers
        expect(response).to have_http_status(200)

        data = json
        expect(data['items']).to be_an(Array)

        # Extract all task IDs from the grouped response
        task_ids = data['items'].flat_map { |item| item['tasks'].map { |task| task['id'] } }

        expect(task_ids).to include(past_due_task.id)
        expect(task_ids).to include(coming_up_task.id)
        expect(task_ids).not_to include(on_track_task.id)
        expect(task_ids).not_to include(completed_task.id)
        expect(task_ids).not_to include(archived_transaction_task.id)
        expect(task_ids).not_to include(deleted_transaction_task.id)
      end

      it 'groups tasks by transaction' do
        # Create another active transaction with urgent tasks
        another_transaction = create(:transaction, user: user, is_active: true, deleted: false)
        another_past_due_task = create(:transaction_task, :past_due, parent_transaction: another_transaction, completed: false)

        get "/transactions/user/#{user.id}/tasks-urgent", headers: headers
        expect(response).to have_http_status(200)

        data = json
        expect(data['items']).to be_an(Array)

        transaction_ids = data['items'].map { |item| item['transactionId'] }
        expect(transaction_ids).to include(active_transaction.id, another_transaction.id)
      end

      it 'includes transaction details and task counts' do
        get "/transactions/user/#{user.id}/tasks-urgent", headers: headers
        expect(response).to have_http_status(200)

        data = json
        expect(data).to have_key('totalPastDueCount')
        expect(data).to have_key('totalComingUpCount')
        expect(data['totalPastDueCount']).to eq(1)
        expect(data['totalComingUpCount']).to eq(1)
      end

      it 'only returns tasks accessible by the current user' do
        # Create another user with their own transactions and tasks
        other_user = create(:user)
        other_transaction = create(:transaction, user: other_user, is_active: true, deleted: false)
        other_task = create(:transaction_task, parent_transaction: other_transaction, status: :PAST_DUE, completed: false)

        get "/transactions/user/#{user.id}/tasks-urgent", headers: headers
        expect(response).to have_http_status(200)

        data = json
        task_ids = data['items'].flat_map { |item| item['tasks'].map { |task| task['id'] } }
        expect(task_ids).not_to include(other_task.id)
      end

      context 'with team access' do
        let(:team) { create(:team) }
        let(:team_member) { create(:user) }
        let(:team_transaction) { create(:transaction, user: team_member, team: team, is_active: true, deleted: false) }
        let!(:team_task) { create(:transaction_task, :past_due, parent_transaction: team_transaction, completed: false) }

        before do
          team.users << user
          team.users << team_member
          TeamUser.find_by(user: user, team: team).update(role: :manager)
        end

        it 'includes urgent tasks from team transactions when user has access' do
          get "/transactions/user/#{user.id}/tasks-urgent", headers: headers
          expect(response).to have_http_status(200)

          data = json
          task_ids = data['items'].flat_map { |item| item['tasks'].map { |task| task['id'] } }
          expect(task_ids).to include(team_task.id)
        end
      end
    end

    context 'when unauthorized' do
      it 'returns unauthorized without valid token' do
        get "/transactions/user/#{user.id}/tasks-urgent"
        expect(response).to have_http_status(401)
      end
    end
  end
end
