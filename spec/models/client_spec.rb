require 'rails_helper'

RSpec.describe Client, type: :model do
  describe 'validations' do
    it 'is valid with valid attributes' do
      client = build(:client)
      expect(client).to be_valid
    end

    it 'is not valid without a name' do
      client = build(:client, name: nil)
      expect(client).not_to be_valid
      expect(client.errors[:name]).to include("can't be blank")
    end

    it 'is not valid without an address' do
      client = build(:client, address: nil)
      expect(client).not_to be_valid
      expect(client.errors[:address]).to include("can't be blank")
    end

    it 'is not valid without a city' do
      client = build(:client, city: nil)
      expect(client).not_to be_valid
      expect(client.errors[:city]).to include("can't be blank")
    end

    it 'is not valid without a state' do
      client = build(:client, state: nil)
      expect(client).not_to be_valid
      expect(client.errors[:state]).to include("can't be blank")
    end

    it 'is not valid without a zip code' do
      client = build(:client, zip_code: nil)
      expect(client).not_to be_valid
      expect(client.errors[:zip_code]).to include("can't be blank")
    end

    it 'is not valid without an email' do
      client = build(:client, email: nil)
      expect(client).not_to be_valid
      expect(client.errors[:email]).to include("can't be blank")
    end

    it 'is not valid without a phone' do
      client = build(:client, phone: nil)
      expect(client).not_to be_valid
      expect(client.errors[:phone]).to include("can't be blank")
    end

    it 'is not valid with a duplicate email for the same user' do
      user = create(:user)
      create(:client, email: 'test@example.com', user: user)
      client = build(:client, email: 'test@example.com', user: user)
      expect(client).not_to be_valid
      expect(client.errors[:email]).to include("has already been taken")
    end

    it 'allows duplicate email for different users' do
      user1 = create(:user)
      user2 = create(:user)

      create(:client, email: 'test@example.com', user: user1)
      client = build(:client, email: 'test@example.com', user: user2)
      expect(client).to be_valid
    end
  end
end
