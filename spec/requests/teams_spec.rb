require 'rails_helper'
require 'swagger_helper'

RSpec.describe "Teams", type: :request do
  let(:subscription_plan) { create(:subscription_plan) }
  let(:owner) { create(:user, subscription_plan: subscription_plan) }
  let(:manager) { create(:user, subscription_plan: subscription_plan) }
  let(:contributor) { create(:user, subscription_plan: subscription_plan) }
  let(:non_member) { create(:user, subscription_plan: subscription_plan) }
  let(:team) { create(:team, name: "Test Team", description: "Test Description", contact_email: "test@example.com") }

  before do
    # Create team with owner, manager, and contributor
    create(:team_user, user: owner, team: team, role: :owner)
    create(:team_user, user: manager, team: team, role: :manager)
    create(:team_user, user: contributor, team: team, role: :contributor)
  end

  path '/teams' do
    get('List teams') do
      tags 'Teams'
      description 'Get all teams for the authenticated user'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'successful') do
        schema type: :array, items: { '$ref' => '#/components/schemas/TeamSummary' }

        let(:Authorization) { auth_headers(owner)[0]['Authorization'] }

        before do
          sign_in owner
        end

        run_test! do |response|
          json_response = JSON.parse(response.body)
          # Owner has 2 teams: the auto-created one from the factory and the test team
          expect(json_response.length).to eq(2)

          # Find the test team in the response
          test_team = json_response.find { |t| t["id"] == team.id }
          expect(test_team).to be_present
          expect(test_team["name"]).to eq("Test Team")
          expect(test_team["description"]).to eq("Test Description")
          expect(test_team["contactEmail"]).to eq("test@example.com")
          expect(test_team["role"]).to eq("owner")
        end
      end

      response(401, 'unauthorized') do
        let(:Authorization) { 'Bearer invalid_token' }
        run_test!
      end
    end
  end

  path '/teams/{id}' do
    parameter name: 'id', in: :path, type: :string, description: 'Team ID'

    get('Get Team') do
      tags 'Teams'
      description 'Get a team by ID with members'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'successful') do
        schema '$ref' => '#/components/schemas/TeamDetail'

        let(:id) { team.id }
        let(:Authorization) { auth_headers(owner)[0]['Authorization'] }
        run_test!
      end

      response(403, 'forbidden') do
        let(:id) { team.id }
        let(:Authorization) { auth_headers(non_member)[0]['Authorization'] }
        run_test!
      end

      response(404, 'not found') do
        let(:id) { 'non-existent-id' }
        let(:Authorization) { auth_headers(owner)[0]['Authorization'] }
        run_test!
      end
    end
  end

  path '/teams/{team_id}/members/{user_id}/role' do
    parameter name: 'team_id', in: :path, type: :string, description: 'Team ID'
    parameter name: 'user_id', in: :path, type: :string, description: 'User ID'

    put('Update Team Member Role') do
      tags 'Teams'
      description 'Update a team member\'s role'
      security [ { bearerAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'

      parameter name: :role_data, in: :body, schema: {
        type: :object,
        properties: {
          role: { type: :string, enum: [ 'owner', 'manager', 'contributor' ], example: 'manager' }
        },
        required: [ 'role' ]
      }

      response(200, 'role updated') do
        schema type: :object,
               properties: {
                 message: { type: :string, example: 'Role updated successfully' },
                 team_user: {
                   type: :object,
                   properties: {
                     id: { type: :string },
                     user_id: { type: :string },
                     team_id: { type: :string },
                     role: { type: :string }
                   }
                 }
               }

        let(:team_id) { team.id }
        let(:user_id) { manager.id }
        let(:Authorization) { auth_headers(owner)[0]['Authorization'] }
        let(:role_data) { { role: 'manager' } }

        run_test!
      end

      response(404, 'team or member not found') do
        let(:team_id) { '999999' }
        let(:user_id) { manager.id }
        let(:Authorization) { auth_headers(owner)[0]['Authorization'] }
        let(:role_data) { { role: 'manager' } }

        run_test!
      end
    end
  end

  path '/teams/{team_id}/members/{user_id}' do
    parameter name: 'team_id', in: :path, type: :string, description: 'Team ID'
    parameter name: 'user_id', in: :path, type: :string, description: 'User ID'

    delete('Remove Team Member') do
      tags 'Teams'
      description 'Remove a member from the team'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'member removed') do
        schema type: :object,
               properties: {
                 message: { type: :string, example: 'Team member removed successfully' }
               }

        let(:team_id) { team.id }
        let(:user_id) { contributor.id }
        let(:Authorization) { auth_headers(owner)[0]['Authorization'] }

        run_test!
      end

      response(422, 'cannot remove last owner') do
        schema type: :object,
               properties: {
                 error: { type: :string, example: 'Cannot remove the last owner of the team' }
               }

        let(:team_id) { team.id }
        let(:user_id) { owner.id }
        let(:Authorization) { auth_headers(owner)[0]['Authorization'] }

        run_test!
      end
    end
  end

  describe "GET /teams/:id" do
    context "when user is a team member" do
      before do
        sign_in contributor
      end

      it "returns the team" do
        get "/teams/#{team.id}"

        expect(response).to have_http_status(:success)
        json_response = JSON.parse(response.body)
        expect(json_response["id"]).to eq(team.id)
        expect(json_response["name"]).to eq("Test Team")
        expect(json_response["description"]).to eq("Test Description")
        expect(json_response["contactEmail"]).to eq("test@example.com")
        expect(json_response["role"]).to eq("contributor")
        expect(json_response["members"]).to be_an(Array)
        expect(json_response["members"].length).to eq(3)
      end
    end

    context "when user is not a team member" do
      before do
        sign_in non_member
      end

      it "returns forbidden" do
        get "/teams/#{team.id}"

        expect(response).to have_http_status(:forbidden)
      end
    end

    context "when team does not exist" do
      before do
        sign_in owner
      end

      it "returns not found" do
        get "/teams/non-existent-id"

        expect(response).to have_http_status(:not_found)
      end
    end
  end

  describe "PUT /teams/:id" do
    let(:update_params) do
      {
        team: {
          name: "Updated Team Name",
          description: "Updated Description",
          contact_email: "updated@example.com"
        }
      }
    end

    context "when user is a team owner" do
      before do
        sign_in owner
      end

      it "updates the team" do
        put "/teams/#{team.id}", params: update_params

        expect(response).to have_http_status(:success)
        json_response = JSON.parse(response.body)
        expect(json_response["name"]).to eq("Updated Team Name")
        expect(json_response["description"]).to eq("Updated Description")
        expect(json_response["contactEmail"]).to eq("updated@example.com")
      end
    end

    context "when user is a team manager" do
      before do
        sign_in manager
      end

      it "updates the team" do
        put "/teams/#{team.id}", params: update_params

        expect(response).to have_http_status(:success)
        json_response = JSON.parse(response.body)
        expect(json_response["name"]).to eq("Updated Team Name")
      end
    end

    context "when user is a team contributor" do
      before do
        sign_in contributor
      end

      it "returns forbidden" do
        put "/teams/#{team.id}", params: update_params

        expect(response).to have_http_status(:forbidden)
      end
    end

    context "when user is not a team member" do
      before do
        sign_in non_member
      end

      it "returns forbidden" do
        put "/teams/#{team.id}", params: update_params

        expect(response).to have_http_status(:forbidden)
      end
    end
  end

  describe "DELETE /teams/:team_id/members/:user_id" do
    context "when user is a team owner" do
      before do
        sign_in owner
      end

      it "removes a team member" do
        expect {
          delete "/teams/#{team.id}/members/#{contributor.id}"
        }.to change { team.team_users.count }.by(-1)

        expect(response).to have_http_status(:success)
        json_response = JSON.parse(response.body)
        expect(json_response["message"]).to eq("Team member removed successfully")

        # Verify the user is no longer in the team
        expect(team.reload.users).not_to include(contributor)
      end

      it "prevents removing the last owner" do
        expect {
          delete "/teams/#{team.id}/members/#{owner.id}"
        }.not_to change { team.team_users.count }

        expect(response).to have_http_status(:unprocessable_entity)
        json_response = JSON.parse(response.body)
        expect(json_response["error"]).to eq("Cannot remove the last owner of the team")
      end

      it "returns not found for non-existent team member" do
        delete "/teams/#{team.id}/members/non-existent-id"

        expect(response).to have_http_status(:not_found)
        json_response = JSON.parse(response.body)
        expect(json_response["error"]).to eq("Team member not found")
      end

      it "returns not found for non-existent team" do
        delete "/teams/non-existent-id/members/#{contributor.id}"

        expect(response).to have_http_status(:not_found)
        json_response = JSON.parse(response.body)
        expect(json_response["error"]).to eq("Team not found")
      end
    end

    context "when user is a team manager" do
      before do
        sign_in manager
      end

      it "removes a team member" do
        expect {
          delete "/teams/#{team.id}/members/#{contributor.id}"
        }.to change { team.team_users.count }.by(-1)

        expect(response).to have_http_status(:success)
        json_response = JSON.parse(response.body)
        expect(json_response["message"]).to eq("Team member removed successfully")
      end

      it "cannot remove an owner" do
        expect {
          delete "/teams/#{team.id}/members/#{owner.id}"
        }.not_to change { team.team_users.count }

        expect(response).to have_http_status(:unprocessable_entity)
        json_response = JSON.parse(response.body)
        expect(json_response["error"]).to eq("Cannot remove the last owner of the team")
      end
    end

    context "when user is a team contributor" do
      before do
        sign_in contributor
      end

      it "returns forbidden" do
        delete "/teams/#{team.id}/members/#{manager.id}"

        expect(response).to have_http_status(:forbidden)
      end
    end

    context "when user is not a team member" do
      before do
        sign_in non_member
      end

      it "returns forbidden" do
        delete "/teams/#{team.id}/members/#{contributor.id}"

        expect(response).to have_http_status(:forbidden)
      end
    end
  end
end
