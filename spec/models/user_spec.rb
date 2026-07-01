require 'rails_helper'

RSpec.describe User, type: :model do
  describe 'associations' do
    it { should have_many(:connected_accounts).dependent(:destroy) }
  end

  describe '#picture' do
    let(:user) { create(:user, picture: 'https://example.com/old-avatar.jpg') }

    context 'when the user has connected accounts with pictures' do
      let!(:connected_account1) { create(:connected_account, user: user, picture: 'https://example.com/avatar1.jpg', updated_at: 1.day.ago) }
      let!(:connected_account2) { create(:connected_account, user: user, picture: 'https://example.com/avatar2.jpg', updated_at: Time.current) }

      it 'returns the picture from the most recently updated connected account' do
        expect(user.picture).to eq('https://example.com/avatar2.jpg')
      end
    end

    context 'when the user has connected accounts but none have pictures' do
      let!(:connected_account) { create(:connected_account, user: user, picture: nil) }

      it 'returns the user\'s picture field' do
        expect(user.picture).to eq('https://example.com/old-avatar.jpg')
      end
    end

    context 'when the user has no connected accounts' do
      it 'returns the user\'s picture field' do
        expect(user.picture).to eq('https://example.com/old-avatar.jpg')
      end
    end
  end

  describe '#connected_with?' do
    let(:user) { create(:user) }

    context 'when the user has a connected account with the provider' do
      let!(:connected_account) { create(:connected_account, user: user, provider: 'google_oauth2') }

      it 'returns true' do
        expect(user.connected_with?('google_oauth2')).to be true
      end
    end

    context 'when the user does not have a connected account with the provider' do
      it 'returns false' do
        expect(user.connected_with?('google_oauth2')).to be false
      end
    end
  end

  describe '#connected_providers' do
    let(:user) { create(:user) }

    context 'when the user has connected accounts' do
      let!(:connected_account1) { create(:connected_account, user: user, provider: 'google_oauth2') }
      let!(:connected_account2) { create(:connected_account, user: user, provider: 'facebook') }
      let!(:connected_account3) { create(:connected_account, user: user, provider: 'google_oauth2') }

      it 'returns an array of unique provider names' do
        expect(user.connected_providers).to match_array([ 'google_oauth2', 'facebook' ])
      end
    end

    context 'when the user has no connected accounts' do
      it 'returns an empty array' do
        expect(user.connected_providers).to be_empty
      end
    end
  end

  describe '#has_stripe_customer?' do
    let(:user) { create(:user) }

    context 'when user has a stripe_customer_id' do
      before { user.update!(stripe_customer_id: 'cus_test123') }

      it 'returns true' do
        expect(user.has_stripe_customer?).to be true
      end
    end

    context 'when user does not have a stripe_customer_id' do
      it 'returns false' do
        expect(user.has_stripe_customer?).to be false
      end
    end
  end

  describe '#stripe_customer' do
    let(:user) { create(:user, stripe_customer_id: 'cus_test123') }

    context 'when Stripe customer retrieval succeeds' do
      let(:mock_customer) { double(id: 'cus_test123', email: user.email) }

      before do
        allow(Stripe::Customer).to receive(:retrieve).with('cus_test123').and_return(mock_customer)
      end

      it 'returns the Stripe customer object' do
        expect(user.stripe_customer).to eq(mock_customer)
      end
    end

    context 'when Stripe customer retrieval fails' do
      before do
        allow(Stripe::Customer).to receive(:retrieve).with('cus_test123').and_raise(
          Stripe::StripeError.new('Customer not found')
        )
      end

      it 'returns nil' do
        expect(user.stripe_customer).to be_nil
      end
    end

    context 'when user has no stripe_customer_id' do
      let(:user) { create(:user, stripe_customer_id: nil) }

      it 'returns nil' do
        expect(user.stripe_customer).to be_nil
      end
    end
  end

  describe '.from_omniauth' do
    let(:auth) do
      OmniAuth::AuthHash.new(
        provider: 'google_oauth2',
        uid: SecureRandom.uuid,
        info: {
          name: 'John Doe',
          last_name: 'Doe',
          nickname: 'John',
          email: 'john.doe@example.com',
          image: 'https://example.com/avatar.jpg'
        },
        credentials: {
          token: 'token123',
          refresh_token: 'refresh123',
          expires_at: Time.current.to_i
        }
      )
    end

    context 'when a connected account with the same provider and uid exists' do
      let(:user) { create(:user) }
      let!(:connected_account) { create(:connected_account, user: user, provider: auth.provider, uid: auth.uid) }

      it 'returns the user associated with the connected account' do
        expect(User.from_omniauth(auth)).to eq(user)
      end

      it 'updates the connected account with the latest data' do
        User.from_omniauth(auth)
        connected_account.reload
        expect(connected_account.picture).to eq(auth.info.image)
        expect(connected_account.auth_data['name']).to eq(auth.info.name)
      end
    end

    context 'when a user is logged in' do
      let(:current_user) { create(:user, email: 'current@example.com') }
      let(:auth_with_different_email) do
        OmniAuth::AuthHash.new(
          provider: 'google_oauth2',
          uid: SecureRandom.uuid,
          info: {
            name: 'Jane Doe',
            last_name: 'Doe',
            nickname: 'Jane',
            email: 'jane.doe@example.com',
            image: 'https://example.com/jane-avatar.jpg'
          },
          credentials: {
            token: 'token456',
            refresh_token: 'refresh456',
            expires_at: Time.current.to_i
          }
        )
      end

      it 'adds the new Google account to the logged-in user\'s connected accounts' do
        expect {
          User.from_omniauth(auth_with_different_email, current_user)
        }.to change { current_user.connected_accounts.count }.by(1)

        connected_account = current_user.connected_accounts.last
        expect(connected_account.provider).to eq(auth_with_different_email.provider)
        expect(connected_account.uid).to eq(auth_with_different_email.uid)
        expect(connected_account.auth_data['email']).to eq(auth_with_different_email.info.email)
      end

      it 'returns the logged-in user' do
        result = User.from_omniauth(auth_with_different_email, current_user)
        expect(result).to eq(current_user)
      end
    end

    context 'when no connected account exists and no user is logged in' do
      context 'when a user with the same email exists' do
        let!(:existing_user) { create(:user, email: auth.info.email) }

        it 'creates a connected account for the existing user' do
          expect {
            User.from_omniauth(auth)
          }.to change { existing_user.connected_accounts.count }.by(1)
        end

        it 'returns the existing user' do
          expect(User.from_omniauth(auth)).to eq(existing_user)
        end
      end

      context 'when no user with the same email exists' do
        it 'creates a new user' do
          expect {
            User.from_omniauth(auth)
          }.to change(User, :count).by(1)
        end

        it 'creates a connected account for the new user' do
          expect {
            User.from_omniauth(auth)
          }.to change(ConnectedAccount, :count).by(1)
        end

        it 'returns the new user' do
          user = User.from_omniauth(auth)
          expect(user).to be_persisted
          expect(user.email).to eq(auth.info.email)
        end
      end
    end
  end

  describe 'iCal token functionality' do
    let(:user) { create(:user) }

    describe '#ensure_ical_token' do
      it 'generates an ical_token on user creation' do
        new_user = build(:user, ical_token: nil)
        new_user.save!
        expect(new_user.ical_token).to be_present
        expect(new_user.ical_token.length).to be >= 32
      end

      it 'does not overwrite existing ical_token' do
        existing_token = 'existing_token_123'
        user.update!(ical_token: existing_token)
        user.ensure_ical_token
        expect(user.ical_token).to eq(existing_token)
      end
    end

    describe '#generate_ical_token' do
      it 'generates a unique token' do
        token1 = user.generate_ical_token
        token2 = user.generate_ical_token
        expect(token1).not_to eq(token2)
      end

      it 'generates URL-safe tokens' do
        token = user.generate_ical_token
        expect(token).to match(/\A[A-Za-z0-9\-_]+\z/)
      end
    end

    describe '#regenerate_ical_token!' do
      it 'changes the ical_token' do
        old_token = user.ical_token
        user.regenerate_ical_token!
        expect(user.ical_token).not_to eq(old_token)
        expect(user.ical_token).to be_present
      end

      it 'persists the new token' do
        user.regenerate_ical_token!
        user.reload
        expect(user.ical_token).to be_present
      end
    end
  end
end
