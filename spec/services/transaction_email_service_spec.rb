require 'rails_helper'

RSpec.describe TransactionEmailService, type: :service do
  let(:user) { create(:user, email: 'owner@example.com') }
  let(:transaction) { create(:transaction, user: user) }
  let(:service) { described_class.new(transaction) }

  describe '#cc_emails_for_recipient' do
    context 'when transaction is invalid' do
      it 'returns empty array when transaction is nil' do
        service = described_class.new(nil)
        expect(service.cc_emails_for_recipient('buyer@example.com')).to eq([])
      end

      it 'returns empty array when transaction has no user' do
        transaction.user = nil
        expect(service.cc_emails_for_recipient('buyer@example.com')).to eq([])
      end

      it 'returns empty array when user has no email' do
        user.update(email: nil)
        expect(service.cc_emails_for_recipient('buyer@example.com')).to eq([])
      end

      it 'returns empty array when transaction has no buyers_and_sellers' do
        transaction.update(buyers_and_sellers: nil)
        expect(service.cc_emails_for_recipient('buyer@example.com')).to eq([])
      end
    end

    context 'when recipient email is invalid' do
      let(:buyers_and_sellers_data) do
        {
          "buyers" => [
            { "email" => "buyer@example.com", "representing" => false }
          ]
        }
      end

      before do
        transaction.update(buyers_and_sellers: buyers_and_sellers_data.to_json)
        transaction.update(representing: [ 'BUYER' ])
      end

      it 'returns empty array when recipient_email is nil' do
        expect(service.cc_emails_for_recipient(nil)).to eq([])
      end

      it 'returns empty array when recipient_email is blank' do
        expect(service.cc_emails_for_recipient('')).to eq([])
      end
    end

    context 'when representing BUYER' do
      let(:buyers_and_sellers_data) do
        {
          "buyers" => [
            {
              "firstName" => "John",
              "lastName" => "Doe",
              "email" => "buyer@example.com",
              "phone" => "555-123-4567",
              "representing" => false
            },
            {
              "firstName" => "Jane",
              "lastName" => "Doe",
              "email" => "jane@example.com",
              "phone" => "555-987-6543",
              "representing" => false
            }
          ],
          "sellers" => [
            {
              "firstName" => "Bob",
              "lastName" => "Smith",
              "email" => "seller@example.com",
              "phone" => "555-111-2222",
              "representing" => false
            }
          ]
        }
      end

      before do
        transaction.update(buyers_and_sellers: buyers_and_sellers_data.to_json)
        transaction.update(representing: [ 'BUYER' ])
      end

      it 'returns owner email when recipient is a buyer' do
        result = service.cc_emails_for_recipient('buyer@example.com')
        expect(result).to eq([ 'owner@example.com' ])
      end

      it 'returns owner email when recipient is another buyer' do
        result = service.cc_emails_for_recipient('jane@example.com')
        expect(result).to eq([ 'owner@example.com' ])
      end

      it 'returns empty array when recipient is a seller' do
        result = service.cc_emails_for_recipient('seller@example.com')
        expect(result).to eq([])
      end

      it 'returns empty array when recipient is not in party of interest' do
        result = service.cc_emails_for_recipient('other@example.com')
        expect(result).to eq([])
      end

      it 'handles case-insensitive email matching' do
        result = service.cc_emails_for_recipient('BUYER@EXAMPLE.COM')
        expect(result).to eq([ 'owner@example.com' ])
      end

      it 'handles emails with whitespace' do
        result = service.cc_emails_for_recipient('  buyer@example.com  ')
        expect(result).to eq([ 'owner@example.com' ])
      end
    end

    context 'when representing SELLER' do
      let(:buyers_and_sellers_data) do
        {
          "buyers" => [
            {
              "email" => "buyer@example.com",
              "representing" => false
            }
          ],
          "sellers" => [
            {
              "email" => "seller@example.com",
              "representing" => false
            },
            {
              "email" => "seller2@example.com",
              "representing" => false
            }
          ]
        }
      end

      before do
        transaction.update(buyers_and_sellers: buyers_and_sellers_data.to_json)
        transaction.update(representing: [ 'SELLER' ])
      end

      it 'returns owner email when recipient is a seller' do
        result = service.cc_emails_for_recipient('seller@example.com')
        expect(result).to eq([ 'owner@example.com' ])
      end

      it 'returns owner email when recipient is another seller' do
        result = service.cc_emails_for_recipient('seller2@example.com')
        expect(result).to eq([ 'owner@example.com' ])
      end

      it 'returns empty array when recipient is a buyer' do
        result = service.cc_emails_for_recipient('buyer@example.com')
        expect(result).to eq([])
      end
    end

    context 'when representing both BUYER and SELLER' do
      let(:buyers_and_sellers_data) do
        {
          "buyers" => [
            { "email" => "buyer@example.com", "representing" => false }
          ],
          "sellers" => [
            { "email" => "seller@example.com", "representing" => false }
          ]
        }
      end

      before do
        transaction.update(buyers_and_sellers: buyers_and_sellers_data.to_json)
        transaction.update(representing: [ 'BUYER', 'SELLER' ])
      end

      it 'returns owner email when recipient is a buyer' do
        result = service.cc_emails_for_recipient('buyer@example.com')
        expect(result).to eq([ 'owner@example.com' ])
      end

      it 'returns owner email when recipient is a seller' do
        result = service.cc_emails_for_recipient('seller@example.com')
        expect(result).to eq([ 'owner@example.com' ])
      end
    end

    context 'when buyers_and_sellers is a hash' do
      let(:buyers_and_sellers_data) do
        {
          "buyers" => [
            { "email" => "buyer@example.com", "representing" => false }
          ]
        }
      end

      before do
        transaction.update(buyers_and_sellers: buyers_and_sellers_data)
        transaction.update(representing: [ 'BUYER' ])
      end

      it 'handles hash format correctly' do
        result = service.cc_emails_for_recipient('buyer@example.com')
        expect(result).to eq([ 'owner@example.com' ])
      end
    end

    context 'when buyers_and_sellers is a JSON string' do
      let(:buyers_and_sellers_data) do
        {
          "buyers" => [
            { "email" => "buyer@example.com", "representing" => false }
          ]
        }
      end

      before do
        transaction.update(buyers_and_sellers: buyers_and_sellers_data.to_json)
        transaction.update(representing: [ 'BUYER' ])
      end

      it 'parses JSON string correctly' do
        result = service.cc_emails_for_recipient('buyer@example.com')
        expect(result).to eq([ 'owner@example.com' ])
      end
    end

    context 'when representing is a string instead of array' do
      let(:buyers_and_sellers_data) do
        {
          "buyers" => [
            { "email" => "buyer@example.com", "representing" => false }
          ]
        }
      end

      before do
        transaction.update(buyers_and_sellers: buyers_and_sellers_data.to_json)
        transaction.update(representing: [ 'BUYER' ])
        # Simulate string value coming from external source (e.g., API)
        allow(transaction).to receive(:representing).and_return('BUYER')
      end

      it 'handles string representing correctly' do
        result = service.cc_emails_for_recipient('buyer@example.com')
        expect(result).to eq([ 'owner@example.com' ])
      end
    end

    context 'when representing is empty' do
      let(:buyers_and_sellers_data) do
        {
          "buyers" => [
            { "email" => "buyer@example.com", "representing" => false }
          ]
        }
      end

      before do
        transaction.update(buyers_and_sellers: buyers_and_sellers_data.to_json)
        transaction.update(representing: [])
      end

      it 'returns empty array' do
        result = service.cc_emails_for_recipient('buyer@example.com')
        expect(result).to eq([])
      end
    end

    context 'when buyers have no email' do
      let(:buyers_and_sellers_data) do
        {
          "buyers" => [
            { "firstName" => "John", "lastName" => "Doe", "email" => nil, "representing" => false }
          ]
        }
      end

      before do
        transaction.update(buyers_and_sellers: buyers_and_sellers_data.to_json)
        transaction.update(representing: [ 'BUYER' ])
      end

      it 'returns empty array when buyer has no email' do
        result = service.cc_emails_for_recipient('buyer@example.com')
        expect(result).to eq([])
      end
    end
  end
end
