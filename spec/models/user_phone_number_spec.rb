require 'rails_helper'

RSpec.describe UserPhoneNumber, type: :model do
  describe 'associations' do
    it { should belong_to(:user) }
  end

  describe 'validations' do
    it { should validate_presence_of(:phone_number) }

    describe 'uniqueness validation' do
      subject { create(:user_phone_number) }
      it { should validate_uniqueness_of(:phone_number).scoped_to(:user_id).case_insensitive }
    end
  end
end
