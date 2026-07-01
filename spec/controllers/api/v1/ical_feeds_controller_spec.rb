require 'rails_helper'

RSpec.describe Api::V1::IcalFeedsController, type: :controller do
  describe 'GET #show' do
    let(:user) { create(:user) }
    let(:transaction) { create(:transaction, user: user) }
    let!(:task) do
      create(:transaction_task,
        parent_transaction: transaction,
        name: 'Test Task',
        due_date: Date.current + 5.days
      )
    end

    context 'with valid token' do
      before do
        user.ensure_ical_token
        user.save!
      end

      it 'returns success' do
        get :show, params: { token: user.ical_token }
        expect(response).to have_http_status(:success)
      end

      it 'returns iCal content type' do
        get :show, params: { token: user.ical_token }
        expect(response.headers['Content-Type']).to include('text/calendar')
      end

      it 'includes Content-Disposition header' do
        get :show, params: { token: user.ical_token }
        expect(response.headers['Content-Disposition']).to include('filename="subi-tasks.ics"')
      end

      it 'returns valid iCal content' do
        get :show, params: { token: user.ical_token }
        expect(response.body).to include('BEGIN:VCALENDAR')
        expect(response.body).to include('END:VCALENDAR')
        expect(response.body).to include('Test Task')
      end

      it 'does not require authentication' do
        # This test verifies that the skip_before_action :authenticate_user works
        expect(controller).not_to receive(:authenticate_user)
        get :show, params: { token: user.ical_token }
      end
    end

    context 'with invalid token' do
      it 'returns unauthorized' do
        get :show, params: { token: 'invalid_token' }
        expect(response).to have_http_status(:unauthorized)
      end

      it 'returns error message' do
        get :show, params: { token: 'invalid_token' }
        expect(response.body).to eq('Invalid token')
      end
    end

    context 'with no token' do
      it 'returns unauthorized' do
        get :show, params: { token: '' }
        expect(response).to have_http_status(:unauthorized)
      end
    end

    context 'when user has no ical_token' do
      before do
        user.update_column(:ical_token, nil)
      end

      it 'returns unauthorized' do
        get :show, params: { token: 'nonexistent' }
        expect(response).to have_http_status(:unauthorized)
      end
    end
  end
end
