require 'rails_helper'

RSpec.describe ClientExtractionService, type: :service do
  let!(:user) { create(:user) }
  let!(:team) { create(:team) }
  let!(:transaction) { create(:transaction, user: user, team: team) }

  before do
    user.teams << team unless user.teams.include?(team)
    user.team_users.first&.update(role: :owner)
  end

  describe '#extract_clients' do
    context 'with valid buyers and sellers data' do
      let(:buyers_and_sellers_data) do
        {
          "buyers" => [
            {
              "firstName" => "John",
              "lastName" => "Doe",
              "email" => "john@example.com",
              "phone" => "(555) 123-4567",
              "representing" => true
            }
          ],
          "sellers" => [
            {
              "firstName" => "Jane",
              "lastName" => "Smith",
              "email" => "jane@example.com",
              "phone" => "555-987-6543",
              "representing" => true
            }
          ]
        }
      end

      it 'creates clients for buyers and sellers' do
        # Create transaction without buyers_and_sellers first to avoid callback
        fresh_transaction = create(:transaction,
          user: user,
          team: team
        )

        # Then update with data, skipping callbacks
        fresh_transaction.update_column(:buyers_and_sellers, buyers_and_sellers_data.to_json)

        service = ClientExtractionService.new(fresh_transaction)

        expect { service.extract_clients }.to change(Client, :count).by(2)

        buyer_client = Client.find_by(email: 'john@example.com')
        seller_client = Client.find_by(email: 'jane@example.com')

        expect(buyer_client).to be_present
        expect(buyer_client.name).to eq('John Doe')
        expect(buyer_client.phone).to eq('5551234567')
        expect(buyer_client.user).to eq(user)
        expect(buyer_client.team).to eq(team)

        expect(seller_client).to be_present
        expect(seller_client.name).to eq('Jane Smith')
        expect(seller_client.phone).to eq('5559876543')
      end

      it 'finds existing clients instead of creating duplicates' do
        # Create an existing client with a unique email
        existing_client = create(:client,
          email: 'john@example.com',
          name: 'John Doe',
          user: user,
          team: team,
          phone: '5551234567'
        )

        # Create transaction without buyers_and_sellers first to avoid callback
        fresh_transaction = create(:transaction,
          user: user,
          team: team
        )

        # Then update with data, skipping callbacks
        fresh_transaction.update_column(:buyers_and_sellers, buyers_and_sellers_data.to_json)

        service = ClientExtractionService.new(fresh_transaction)

        expect { service.extract_clients }.to change(Client, :count).by(1) # Only seller created

        # Get the clients again to check
        clients = service.extract_clients
        expect(clients).to include(existing_client)

        # Verify the existing client was reused
        buyer_client = Client.find_by(email: 'john@example.com')
        expect(buyer_client.id).to eq(existing_client.id)
      end
    end

    context 'with non-represented clients' do
      let(:buyers_and_sellers_data) do
        {
          "buyers" => [
            {
              "firstName" => "John",
              "lastName" => "Doe",
              "email" => "john@example.com",
              "phone" => "(555) 123-4567",
              "representing" => false
            }
          ],
          "sellers" => [
            {
              "firstName" => "Jane",
              "lastName" => "Smith",
              "email" => "jane@example.com",
              "phone" => "555-987-6543",
              "representing" => false
            }
          ]
        }
      end

      it 'does not create clients when not representing them' do
        # Create transaction without buyers_and_sellers first to avoid callback
        fresh_transaction = create(:transaction,
          user: user,
          team: team
        )

        # Then update with data, skipping callbacks
        fresh_transaction.update_column(:buyers_and_sellers, buyers_and_sellers_data.to_json)

        service = ClientExtractionService.new(fresh_transaction)

        expect { service.extract_clients }.not_to change(Client, :count)

        clients = service.extract_clients
        expect(clients).to be_empty
      end
    end

    context 'with double-encoded JSON' do
      let(:buyers_and_sellers_data) do
        {
          "buyers" => [
            {
              "firstName" => "John",
              "lastName" => "Doe",
              "email" => "john@example.com",
              "phone" => "(555) 123-4567",
              "representing" => true
            }
          ],
          "sellers" => []
        }
      end

      it 'handles double-encoded JSON correctly' do
        # Simulate double-encoded JSON as seen in logs
        double_encoded = buyers_and_sellers_data.to_json.to_json

        # Create transaction without buyers_and_sellers first to avoid callback
        fresh_transaction = create(:transaction,
          user: user,
          team: team
        )

        # Then update with data, skipping callbacks
        fresh_transaction.update_column(:buyers_and_sellers, double_encoded)

        service = ClientExtractionService.new(fresh_transaction)

        expect { service.extract_clients }.to change(Client, :count).by(1)

        client = Client.find_by(email: 'john@example.com')
        expect(client).to be_present
        expect(client.name).to eq('John Doe')
      end
    end

    context 'with missing required data' do
      let(:incomplete_data) do
        {
          "buyers" => [
            {
              "firstName" => "John",
              "representing" => true
              # Missing lastName, email, and phone
            }
          ],
          "sellers" => [
            {
              "firstName" => "Jane",
              "lastName" => "Smith",
              "email" => "jane@example.com",
              "representing" => true
              # Has email but missing phone - should still create
            }
          ]
        }
      end

      it 'only creates clients with sufficient data' do
        # Create transaction without buyers_and_sellers first to avoid callback
        fresh_transaction = create(:transaction,
          user: user,
          team: team
        )

        # Then update with data, skipping callbacks
        fresh_transaction.update_column(:buyers_and_sellers, incomplete_data.to_json)

        service = ClientExtractionService.new(fresh_transaction)

        expect { service.extract_clients }.to change(Client, :count).by(1) # Only seller created

        seller_client = Client.find_by(email: 'jane@example.com')
        expect(seller_client).to be_present
        expect(seller_client.name).to eq('Jane Smith')
      end
    end

    context 'with nil buyers_and_sellers' do
      it 'returns empty array' do
        # Create transaction without buyers_and_sellers first to avoid callback
        fresh_transaction = create(:transaction,
          user: user,
          team: team
        )

        # Update with nil, skipping callbacks
        fresh_transaction.update_column(:buyers_and_sellers, nil)

        service = ClientExtractionService.new(fresh_transaction)
        expect(service.extract_clients).to eq([])
      end
    end

    context 'phone number normalization' do
      let(:buyers_data) do
        {
          "buyers" => [
            {
              "firstName" => "John",
              "lastName" => "Doe",
              "email" => "john@example.com",
              "phone" => "+1 (555) 123-4567",
              "representing" => true
            }
          ],
          "sellers" => []
        }
      end

      it 'normalizes phone numbers correctly' do
        # Create transaction without buyers_and_sellers first to avoid callback
        fresh_transaction = create(:transaction,
          user: user,
          team: team
        )

        # Then update with data, skipping callbacks
        fresh_transaction.update_column(:buyers_and_sellers, buyers_data.to_json)

        service = ClientExtractionService.new(fresh_transaction)
        service.extract_clients

        client = Client.find_by(email: 'john@example.com')
        expect(client.phone).to eq('5551234567')
      end
    end
  end

  describe 'address parsing' do
    let(:transaction_with_address) do
      create(:transaction,
        user: user,
        team: team,
        address: "123 Main St, Anytown, CA 12345"
      )
    end

    let(:buyers_data) do
      {
        "buyers" => [
          {
            "firstName" => "John",
            "lastName" => "Doe",
            "email" => "john@example.com",
            "phone" => "5551234567",
            "representing" => true
          }
        ],
        "sellers" => []
      }
    end

    it 'extracts address components from transaction address' do
      # Update with data, skipping callbacks
      transaction_with_address.update_column(:buyers_and_sellers, buyers_data.to_json)

      service = ClientExtractionService.new(transaction_with_address)
      service.extract_clients

      client = Client.find_by(email: 'john@example.com')
      expect(client.address).to eq("123 Main St, Anytown, CA 12345")
      expect(client.city).to eq("Anytown")
      expect(client.state).to eq("CA")
      expect(client.zip_code).to eq("12345")
    end
  end
end
