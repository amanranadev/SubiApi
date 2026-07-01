require 'rails_helper'

RSpec.describe UserEmail, type: :model do
  describe 'associations' do
    it { should belong_to(:user) }
  end

  describe 'validations' do
    it { should validate_presence_of(:email) }

    it 'validates uniqueness of email scoped to user_id' do
      user = create(:user)
      create(:user_email, user: user, email: 'test@example.com')

      duplicate_email = build(:user_email, user: user, email: 'test@example.com')
      expect(duplicate_email).not_to be_valid
      expect(duplicate_email.errors[:email]).to include('has already been taken')

      # Email should be valid for a different user
      different_user = create(:user)
      valid_email = build(:user_email, user: different_user, email: 'test@example.com')
      expect(valid_email).to be_valid
    end
  end

  describe 'factory' do
    it 'has a valid factory' do
      expect(build(:user_email)).to be_valid
    end
  end
end
