require 'rails_helper'
require 'swagger_helper'

RSpec.describe "TeamInvitations", type: :request do
  let(:subscription_plan) { create(:subscription_plan) }
  let(:owner) { create(:user, subscription_plan: subscription_plan) }
  let(:manager) { create(:user, subscription_plan: subscription_plan) }
  let(:contributor) { create(:user, subscription_plan: subscription_plan) }
  let(:team) { create(:team) }
  let(:invited_email) { "invited@example.com" }

  before do
    # Create team with owner, manager, and contributor
    create(:team_user, user: owner, team: team, role: :owner)
    create(:team_user, user: manager, team: team, role: :manager)
    create(:team_user, user: contributor, team: team, role: :contributor)
  end

  path '/team_invitations' do
    get('List Team Invitations') do
      tags 'Team Invitations'
      description 'Get all team invitations for teams where user is owner/manager'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'successful') do
        schema type: :array,
               items: {
                 type: :object,
                 properties: {
                   id: { type: :string },
                   email: { type: :string },
                   role: { type: :string, enum: [ 'owner', 'manager', 'contributor' ] },
                   status: { type: :string, enum: [ 'pending', 'accepted', 'rejected' ] },
                   team_id: { type: :string },
                   team_name: { type: :string },
                   token: { type: :string },
                   expires_at: { type: :string, format: :datetime },
                   created_at: { type: :string, format: :datetime }
                 }
               }

        let(:Authorization) { auth_headers(owner)[0]['Authorization'] }

        before do
          create(:team_invitation, team: team, email: 'pending@example.com')
        end

        run_test!
      end
    end

    post('Create Team Invitation') do
      tags 'Team Invitations'
      description 'Invite a user to join a team'
      security [ { bearerAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'

      parameter name: :invitation_data, in: :body, schema: {
        type: :object,
        properties: {
          team_id: { type: :string },
          email: { type: :string, format: :email, example: 'user@example.com' },
          role: { type: :string, enum: [ 'owner', 'manager', 'contributor' ], example: 'contributor' }
        },
        required: [ 'team_id', 'email', 'role' ]
      }

      response(201, 'invitation created') do
        schema type: :object,
               properties: {
                 id: { type: :string },
                 email: { type: :string },
                 role: { type: :string },
                 status: { type: :string, example: 'pending' },
                 team_id: { type: :string },
                 token: { type: :string },
                 expires_at: { type: :string, format: :datetime }
               }

        let(:Authorization) { auth_headers(owner)[0]['Authorization'] }
        let(:invitation_data) { { team_id: team.id, email: invited_email, role: 'contributor' } }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['email']).to eq(invited_email)
        end
      end

      response(422, 'validation errors') do
        schema type: :object,
               properties: {
                 errors: {
                   type: :array,
                   items: { type: :string },
                   example: [ 'Email cannot be your own email address', 'Email already belongs to a team member' ]
                 }
               }

        let(:Authorization) { auth_headers(owner)[0]['Authorization'] }
        let(:invitation_data) { { team_id: team.id, email: owner.email, role: 'contributor' } }

        run_test!
      end

      response(403, 'forbidden') do
        let(:Authorization) { auth_headers(contributor)[0]['Authorization'] }
        let(:invitation_data) { { team_id: team.id, email: invited_email, role: 'contributor' } }

        run_test!
      end
    end
  end

  path '/team_invitations/{token}' do
    parameter name: 'token', in: :path, type: :string, description: 'Invitation token'

    get('Show Team Invitation') do
      tags 'Team Invitations'
      description 'Get invitation details by token'
      produces 'application/json'

      response(200, 'invitation found') do
        schema type: :object,
               properties: {
                 id: { type: :string },
                 email: { type: :string },
                 role: { type: :string },
                 status: { type: :string },
                 team: {
                   type: :object,
                   properties: {
                     id: { type: :string },
                     name: { type: :string },
                     description: { type: :string, nullable: true }
                   }
                 },
                 expires_at: { type: :string, format: :datetime }
               }

        let(:invitation) { create(:team_invitation, team: team, email: invited_email) }
        let(:token) { invitation.generate_token_for(:invitation) }

        run_test!
      end

      response(404, 'invitation not found') do
        let(:token) { 'invalid_token' }
        run_test!
      end
    end
  end

  path '/team_invitations/{token}/accept' do
    parameter name: 'token', in: :path, type: :string, description: 'Invitation token'

    post('Accept Team Invitation') do
      tags 'Team Invitations'
      description 'Accept a team invitation'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'invitation accepted') do
        schema type: :object,
               properties: {
                 message: { type: :string, example: 'Invitation accepted successfully' },
                 team: {
                   type: :object,
                   properties: {
                     id: { type: :string },
                     name: { type: :string }
                   }
                 }
               }

        let(:invitation) { create(:team_invitation, team: team, email: invited_email) }
        let(:token) { invitation.generate_token_for(:invitation) }
        let(:new_user) { create(:user, email: invited_email, subscription_plan: subscription_plan) }
        let(:Authorization) { auth_headers(new_user)[0]['Authorization'] }

        run_test!
      end

      response(404, 'invitation expired or invalid') do
        let(:token) { 'invalid_token' }
        let(:Authorization) { auth_headers(owner)[0]['Authorization'] }
        run_test!
      end
    end
  end

  path '/team_invitations/{token}/reject' do
    parameter name: 'token', in: :path, type: :string, description: 'Invitation token'

    post('Reject Team Invitation') do
      tags 'Team Invitations'
      description 'Reject a team invitation'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'invitation rejected') do
        schema type: :object,
               properties: {
                 message: { type: :string, example: 'Invitation rejected successfully' }
               }

        let(:invitation) { create(:team_invitation, team: team, email: invited_email) }
        let(:token) { invitation.generate_token_for(:invitation) }
        let(:new_user) { create(:user, email: invited_email, subscription_plan: subscription_plan) }
        let(:Authorization) { auth_headers(new_user)[0]['Authorization'] }

        run_test!
      end
    end
  end

  path '/team_invitations/{id}/resend' do
    parameter name: 'id', in: :path, type: :string, description: 'Invitation ID'

    post('Resend Team Invitation') do
      tags 'Team Invitations'
      description 'Resend a team invitation email'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'invitation resent') do
        schema type: :object,
               properties: {
                 message: { type: :string, example: 'Invitation resent successfully' }
               }

        let(:invitation) { create(:team_invitation, team: team, email: invited_email) }
        let(:id) { invitation.id }
        let(:Authorization) { auth_headers(owner)[0]['Authorization'] }

        run_test!
      end
    end
  end

  path '/team_invitations/{id}/cancel' do
    parameter name: 'id', in: :path, type: :string, description: 'Invitation ID'

    delete('Cancel Team Invitation') do
      tags 'Team Invitations'
      description 'Cancel a pending team invitation'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'invitation cancelled') do
        schema type: :object,
               properties: {
                 message: { type: :string, example: 'Invitation cancelled successfully' }
               }

        let(:invitation) { create(:team_invitation, team: team, email: invited_email) }
        let(:id) { invitation.id }
        let(:Authorization) { auth_headers(owner)[0]['Authorization'] }

        run_test!
      end
    end
  end

  describe "POST /team_invitations" do
    context "when user is a manager" do
      before do
        sign_in manager
      end

      it "creates a new invitation" do
        expect {
          post "/team_invitations", params: { team_id: team.id, email: invited_email, role: "contributor" }
        }.to change(TeamInvitation, :count).by(1)

        expect(response).to have_http_status(:created)
      end
    end

    context "when user is a contributor" do
      before do
        sign_in contributor
      end

      it "returns forbidden" do
        post "/team_invitations", params: { team_id: team.id, email: invited_email, role: "contributor" }

        expect(response).to have_http_status(:forbidden)
      end
    end
  end

  describe "GET /team_invitations/:token" do
    let(:team_invitation) { create(:team_invitation, team: team, email: invited_email) }
    let(:token) { team_invitation.generate_token_for(:invitation) }

    it "returns the invitation" do
      get "/team_invitations/#{token}"

      expect(response).to have_http_status(:success)
      expect(JSON.parse(response.body)["email"]).to eq(invited_email)
    end

    it "returns not found for invalid token" do
      get "/team_invitations/invalid-token"

      expect(response).to have_http_status(:not_found)
    end
  end

  describe "POST /team_invitations/:token/accept" do
    let(:team_invitation) { create(:team_invitation, team: team, email: invited_email) }
    let(:new_user) { create(:user, email: invited_email, subscription_plan: subscription_plan) }
    let(:token) { team_invitation.generate_token_for(:invitation) }

    before do
      sign_in new_user
    end

    it "accepts the invitation" do
      post "/team_invitations/#{token}/accept"

      expect(response).to have_http_status(:success)
      expect(JSON.parse(response.body)["message"]).to eq("Invitation accepted")

      # Check that the user is now part of the team
      # Reload the team to get the updated users collection
      expect(team.reload.users).to include(new_user)
    end

    it "returns not found for invalid token" do
      post "/team_invitations/invalid-token/accept"

      expect(response).to have_http_status(:not_found)
    end
  end

  describe "POST /team_invitations/:token/reject" do
    let(:team_invitation) { create(:team_invitation, team: team, email: invited_email) }
    let(:new_user) { create(:user, email: invited_email, subscription_plan: subscription_plan) }
    let(:token) { team_invitation.generate_token_for(:invitation) }

    before do
      sign_in new_user
    end

    it "rejects the invitation" do
      post "/team_invitations/#{token}/reject"

      expect(response).to have_http_status(:success)
      expect(JSON.parse(response.body)["message"]).to eq("Invitation rejected")

      # Check that the invitation is now rejected
      expect(team_invitation.reload.status).to eq("rejected")
    end

    it "returns not found for invalid token" do
      post "/team_invitations/invalid-token/reject"

      expect(response).to have_http_status(:not_found)
    end
  end

  describe "POST /team_invitations/:id/resend" do
    context "when user is an owner" do
      before do
        sign_in owner
        @team_invitation = create(:team_invitation, team: team, email: invited_email)
      end

      it "resends the invitation" do
        expect {
          post "/team_invitations/#{@team_invitation.id}/resend"
        }.to have_enqueued_job.on_queue("mailers")

        expect(response).to have_http_status(:success)
        json_response = JSON.parse(response.body)
        expect(json_response["message"]).to eq("Invitation resent successfully")
        expect(json_response["team_invitation"]["email"]).to eq(invited_email)
      end

      it "returns not found for invalid id" do
        post "/team_invitations/invalid-id/resend"

        expect(response).to have_http_status(:not_found)
      end

      it "returns error for non-pending invitation" do
        # Accept the invitation first
        @team_invitation.update!(status: :accepted)

        post "/team_invitations/#{@team_invitation.id}/resend"

        expect(response).to have_http_status(:unprocessable_entity)
        json_response = JSON.parse(response.body)
        expect(json_response["error"]).to eq("Cannot resend invitation that has been accepted")
      end
    end

    context "when user is a manager" do
      before do
        sign_in manager
        @team_invitation = create(:team_invitation, team: team, email: invited_email)
      end

      it "resends the invitation" do
        expect {
          post "/team_invitations/#{@team_invitation.id}/resend"
        }.to have_enqueued_job.on_queue("mailers")

        expect(response).to have_http_status(:success)
      end
    end

    context "when user is a contributor" do
      before do
        sign_in contributor
        @team_invitation = create(:team_invitation, team: team, email: invited_email)
      end

      it "returns forbidden" do
        post "/team_invitations/#{@team_invitation.id}/resend"

        expect(response).to have_http_status(:forbidden)
        json_response = JSON.parse(response.body)
        expect(json_response["error"]).to eq("You are not authorized to resend this invitation")
      end
    end
  end

  describe "PUT /team_invitations/:id" do
    context "when user is an owner" do
      before do
        sign_in owner
        @team_invitation = create(:team_invitation, team: team, email: invited_email, role: :contributor)
      end

      it "updates the invitation role" do
        put "/team_invitations/#{@team_invitation.id}", params: { role: "manager" }

        expect(response).to have_http_status(:success)
        json_response = JSON.parse(response.body)
        expect(json_response["message"]).to eq("Invitation updated successfully")
        expect(json_response["team_invitation"]["role"]).to eq("manager")

        # Verify the role was updated in the database
        expect(@team_invitation.reload.role).to eq("manager")
      end

      it "returns not found for invalid id" do
        put "/team_invitations/invalid-id", params: { role: "manager" }

        expect(response).to have_http_status(:not_found)
      end

      it "returns error for non-pending invitation" do
        # Accept the invitation first
        @team_invitation.update!(status: :accepted)

        put "/team_invitations/#{@team_invitation.id}", params: { role: "manager" }

        expect(response).to have_http_status(:unprocessable_entity)
        json_response = JSON.parse(response.body)
        expect(json_response["error"]).to eq("Cannot update invitation that has been accepted")
      end
    end

    context "when user is a manager" do
      before do
        sign_in manager
        @team_invitation = create(:team_invitation, team: team, email: invited_email, role: :contributor)
      end

      it "updates the invitation role" do
        put "/team_invitations/#{@team_invitation.id}", params: { role: "manager" }

        expect(response).to have_http_status(:success)
        json_response = JSON.parse(response.body)
        expect(json_response["message"]).to eq("Invitation updated successfully")
        expect(json_response["team_invitation"]["role"]).to eq("manager")
      end
    end

    context "when user is a contributor" do
      before do
        sign_in contributor
        @team_invitation = create(:team_invitation, team: team, email: invited_email, role: :contributor)
      end

      it "returns forbidden" do
        put "/team_invitations/#{@team_invitation.id}", params: { role: "manager" }

        expect(response).to have_http_status(:forbidden)
        json_response = JSON.parse(response.body)
        expect(json_response["error"]).to eq("You are not authorized to update this invitation")
      end
    end
  end

  describe "DELETE /team_invitations/:id/cancel" do
    context "when user is an owner" do
      before do
        sign_in owner
        @team_invitation = create(:team_invitation, team: team, email: invited_email)
        @token = @team_invitation.generate_token_for(:invitation)
      end

      it "cancels the invitation" do
        expect {
          delete "/team_invitations/#{@team_invitation.id}/cancel"
        }.to change(TeamInvitation, :count).by(-1)

        expect(response).to have_http_status(:success)
        json_response = JSON.parse(response.body)
        expect(json_response["message"]).to eq("Invitation canceled successfully")
      end

      it "returns not found for invalid token" do
        delete "/team_invitations/invalid-id/cancel"

        expect(response).to have_http_status(:not_found)
      end

      it "returns error for non-pending invitation" do
        # Accept the invitation first
        @team_invitation.update!(status: :accepted)

        expect {
          delete "/team_invitations/#{@team_invitation.id}/cancel"
        }.not_to change(TeamInvitation, :count)

        expect(response).to have_http_status(:unprocessable_entity)
        json_response = JSON.parse(response.body)
        expect(json_response["error"]).to eq("Cannot cancel invitation that has been accepted")
      end
    end

    context "when user is a manager" do
      before do
        sign_in manager
        @team_invitation = create(:team_invitation, team: team, email: invited_email)
        @token = @team_invitation.generate_token_for(:invitation)
      end

      it "cancels the invitation" do
        expect {
          delete "/team_invitations/#{@team_invitation.id}/cancel"
        }.to change(TeamInvitation, :count).by(-1)

        expect(response).to have_http_status(:success)
        json_response = JSON.parse(response.body)
        expect(json_response["message"]).to eq("Invitation canceled successfully")
      end
    end

    context "when user is a contributor" do
      before do
        sign_in contributor
        @team_invitation = create(:team_invitation, team: team, email: invited_email)
        @token = @team_invitation.generate_token_for(:invitation)
      end

      it "returns forbidden" do
        expect {
          delete "/team_invitations/#{@team_invitation.id}/cancel"
        }.not_to change(TeamInvitation, :count)

        expect(response).to have_http_status(:forbidden)
        json_response = JSON.parse(response.body)
        expect(json_response["error"]).to eq("You are not authorized to cancel this invitation")
      end
    end
  end
end
