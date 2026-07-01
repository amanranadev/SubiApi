require 'rails_helper'

RSpec.describe Contact, type: :model do
  let(:user) { create(:user) }
  let(:contact) { build(:contact, user: user) }

  describe 'associations' do
    it { should belong_to(:user) }
  end

  describe 'validations' do
    it { should validate_presence_of(:vendor_type) }

    it 'validates email uniqueness scoped to user_id' do
      existing_contact = create(:contact, user: user, email: 'test@example.com')
      new_contact = build(:contact, user: user, email: 'test@example.com')
      expect(new_contact).not_to be_valid
      expect(new_contact.errors[:email]).to include('has already been taken')
    end

    it 'validates external_id uniqueness scoped to external_provider' do
      existing_contact = create(:contact, user: user, external_id: '123', external_provider: 'gmail')
      new_contact = build(:contact, user: user, external_id: '123', external_provider: 'gmail')
      expect(new_contact).not_to be_valid
      expect(new_contact.errors[:external_id]).to include('has already been taken')
    end
  end

  describe 'scopes' do
    let!(:favorite_contact) { create(:contact, user: user, is_favorite: true) }
    let!(:regular_contact) { create(:contact, user: user, is_favorite: false) }
    let!(:gmail_contact) { create(:contact, user: user, external_provider: 'gmail') }
    let!(:outlook_contact) { create(:contact, user: user, external_provider: 'outlook') }

    describe '.favorites' do
      it 'returns only favorite contacts' do
        expect(Contact.favorites).to include(favorite_contact)
        expect(Contact.favorites).not_to include(regular_contact)
      end
    end

    describe '.by_vendor_type' do
      it 'filters by vendor type' do
        contact.save!
        expect(Contact.by_vendor_type('Electrician')).to include(contact)
      end
    end

    describe '.by_provider' do
      it 'filters by external provider' do
        expect(Contact.by_provider('gmail')).to include(gmail_contact)
        expect(Contact.by_provider('outlook')).to include(outlook_contact)
      end
    end

    describe '.search' do
      let!(:john_contact) { create(:contact, user: user, individual_name: 'John Smith', company_name: 'John Company', email: 'john@example.com', phone_number: '555-1111') }
      let!(:jane_contact) { create(:contact, user: user, individual_name: 'Jane Doe', company_name: 'Jane Company', email: 'jane@example.com', phone_number: '555-2222') }

      it 'searches by name' do
        expect(Contact.search('John')).to include(john_contact)
        expect(Contact.search('John')).not_to include(jane_contact)
      end
    end
  end

  describe 'instance methods' do
    describe '#display_name' do
      context 'when individual_name is present' do
        let(:contact) { build(:contact, individual_name: 'John Smith', company_name: 'ABC Corp') }

        it 'returns individual name' do
          expect(contact.display_name).to eq('John Smith')
        end
      end

      context 'when only company_name is present' do
        let(:contact) { build(:contact, individual_name: nil, company_name: 'ABC Corp') }

        it 'returns company name' do
          expect(contact.display_name).to eq('ABC Corp')
        end
      end

      context 'when neither is present' do
        let(:contact) { build(:contact, individual_name: nil, company_name: nil) }

        it 'returns default name' do
          expect(contact.display_name).to eq('Unnamed Contact')
        end
      end
    end

    describe '#is_imported?' do
      context 'when external_id and external_provider are present' do
        let(:contact) { build(:contact, external_id: '123', external_provider: 'gmail') }

        it 'returns true' do
          expect(contact.is_imported?).to be true
        end
      end

      context 'when external_id is missing' do
        let(:contact) { build(:contact, external_id: nil, external_provider: 'gmail') }

        it 'returns false' do
          expect(contact.is_imported?).to be false
        end
      end
    end

    describe '#provider_display_name' do
      context 'for gmail' do
        let(:contact) { build(:contact, external_provider: 'gmail') }

        it 'returns Gmail' do
          expect(contact.provider_display_name).to eq('Gmail')
        end
      end

      context 'for outlook' do
        let(:contact) { build(:contact, external_provider: 'outlook') }

        it 'returns Outlook' do
          expect(contact.provider_display_name).to eq('Outlook')
        end
      end

      context 'for manual entry' do
        let(:contact) { build(:contact, external_provider: nil) }

        it 'returns Manual' do
          expect(contact.provider_display_name).to eq('Manual')
        end
      end
    end
  end

  describe 'callbacks' do
    describe 'before_save' do
      describe '#normalize_phone_number' do
        it 'formats US phone numbers' do
          contact.phone_number = '5551234567'
          contact.save
          expect(contact.phone_number).to eq('(555) 123-4567')
        end

        it 'preserves international numbers' do
          contact.phone_number = '+1234567890'
          contact.save
          expect(contact.phone_number).to eq('+1234567890')
        end
      end

      describe '#normalize_email' do
        it 'downcases and strips email' do
          contact.email = '  test@example.com  '
          contact.save!
          expect(contact.email).to eq('test@example.com')
        end
      end
    end
  end
end
