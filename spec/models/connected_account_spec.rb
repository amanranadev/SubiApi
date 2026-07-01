require 'rails_helper'

RSpec.describe ConnectedAccount, type: :model do
  describe 'associations' do
    it { should belong_to(:user) }
    it { should have_many(:connected_account_calendar_events).dependent(:destroy) }
  end

  describe 'validations' do
    it { should validate_presence_of(:provider) }
    it { should validate_presence_of(:uid) }

    it 'validates uniqueness of provider scoped to uid' do
      create(:connected_account)
      should validate_uniqueness_of(:provider).scoped_to(:uid)
    end
  end

  describe '.find_or_create_from_auth' do
    let(:user) { create(:user) }
    let(:auth) do
      double(
        provider: 'google_oauth2',
        uid: '123456789',
        info: double(
          email: 'test@example.com',
          name: 'Test User',
          last_name: 'User',
          nickname: 'testuser',
          image: 'https://example.com/avatar.jpg'
        ),
        credentials: double(
          token: 'test_token',
          refresh_token: 'test_refresh_token',
          expires_at: Time.now.to_i
        )
      )
    end

    context 'when a connected account already exists' do
      let!(:connected_account) { create(:connected_account, user: user, provider: 'google_oauth2', uid: '123456789') }

      it 'updates the existing connected account' do
        expect {
          ConnectedAccount.find_or_create_from_auth(auth, user)
        }.not_to change(ConnectedAccount, :count)

        connected_account.reload
        expect(connected_account.picture).to eq('https://example.com/avatar.jpg')
        expect(connected_account.auth_data['name']).to eq('Test User')
      end
    end

    context 'when a connected account does not exist' do
      it 'creates a new connected account' do
        expect {
          ConnectedAccount.find_or_create_from_auth(auth, user)
        }.to change(ConnectedAccount, :count).by(1)

        connected_account = ConnectedAccount.last
        expect(connected_account.user).to eq(user)
        expect(connected_account.provider).to eq('google_oauth2')
        expect(connected_account.uid).to eq('123456789')
        expect(connected_account.picture).to eq('https://example.com/avatar.jpg')
        expect(connected_account.auth_data['name']).to eq('Test User')
      end
    end
  end

  describe 'deleting connected account with calendar events' do
    let(:user) { create(:user) }
    let(:connected_account) { create(:connected_account, :microsoft, :with_selected_calendar, user: user) }
    let(:transaction) { create(:transaction, user: user) }
    let(:transaction_task) { create(:transaction_task, parent_transaction: transaction) }

    context 'when connected account has calendar events' do
      let!(:calendar_event) do
        create(:connected_account_calendar_event,
          transaction_task: transaction_task,
          connected_account: connected_account,
          external_event_id: 'event_123',
          external_calendar_id: connected_account.selected_calendar_id
        )
      end

      it 'deletes associated calendar events when destroyed' do
        expect { connected_account.destroy }.to change(ConnectedAccountCalendarEvent, :count).by(-1)
      end

      it 'does not raise foreign key constraint error' do
        expect { connected_account.destroy }.not_to raise_error
      end

      it 'successfully removes the connected account' do
        connected_account.destroy
        expect(ConnectedAccount.find_by(id: connected_account.id)).to be_nil
      end
    end

    context 'when connected account has multiple calendar events' do
      let!(:calendar_events) do
        3.times.map do |i|
          task = create(:transaction_task, parent_transaction: transaction)
          create(:connected_account_calendar_event,
            transaction_task: task,
            connected_account: connected_account,
            external_event_id: "event_#{i}",
            external_calendar_id: connected_account.selected_calendar_id
          )
        end
      end

      it 'deletes all associated calendar events' do
        expect { connected_account.destroy }.to change(ConnectedAccountCalendarEvent, :count).by(-3)
      end
    end
  end
end
