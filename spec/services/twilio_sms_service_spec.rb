require 'rails_helper'

RSpec.describe TwilioSmsService do
  let(:service) { described_class.new }
  let(:user) { create(:user) }
  let!(:user_phone_number) { create(:user_phone_number, user: user, phone_number: '1234567890') }

  before do
    # Mock Twilio credentials
    allow(Rails.application.credentials).to receive(:dig).and_call_original
    allow(Rails.application.credentials).to receive(:dig).with(:twilio, :account_sid).and_return('test_account_sid')
    allow(Rails.application.credentials).to receive(:dig).with(:twilio, :auth_token).and_return('test_auth_token')
    allow(Rails.application.credentials).to receive(:dig).with(:twilio, :phone_number).and_return('+15551234567')
  end

  describe '#send_sms' do
    let(:mock_twilio_client) { double('Twilio::REST::Client') }
    let(:mock_messages) { double('messages') }
    let(:mock_message) { double('message', sid: 'test_sid', status: 'sent') }

    before do
      allow(Twilio::REST::Client).to receive(:new).and_return(mock_twilio_client)
      allow(mock_twilio_client).to receive(:messages).and_return(mock_messages)
    end

    context 'with valid phone number and message' do
      it 'sends SMS successfully' do
        # Phone number will be normalized from '1234567890' to '+11234567890'
        expect(mock_messages).to receive(:create).with(
          from: '+15551234567',
          to: '+11234567890',
          body: 'Test message'
        ).and_return(mock_message)

        result = service.send_sms('1234567890', 'Test message')

        expect(result[:success]).to be true
        expect(result[:message_sid]).to eq('test_sid')
        expect(result[:status]).to eq('sent')
      end
    end

    context 'with invalid phone number' do
      it 'returns failure for invalid phone number' do
        result = service.send_sms('invalid', 'Test message')

        expect(result[:success]).to be false
        expect(result[:error]).to be_present
      end
    end

    context 'with empty message' do
      it 'returns failure for empty message' do
        result = service.send_sms('1234567890', '')

        expect(result[:success]).to be false
        expect(result[:error]).to be_present
      end
    end

    context 'when Twilio raises an error' do
      it 'handles Twilio REST error' do
        allow(mock_messages).to receive(:create).and_raise(StandardError, 'Test error')

        result = service.send_sms('1234567890', 'Test message')

        expect(result[:success]).to be false
        expect(result[:error]).to eq('Test error')
      end
    end
  end

  describe '#send_notification_sms' do
    let(:mock_twilio_client) { double('Twilio::REST::Client') }
    let(:mock_messages) { double('messages') }
    let(:mock_message) { double('message', sid: 'test_sid', status: 'sent') }

    before do
      allow(Twilio::REST::Client).to receive(:new).and_return(mock_twilio_client)
      allow(mock_twilio_client).to receive(:messages).and_return(mock_messages)
    end

    context 'when user has phone number and SMS enabled' do
      before do
        allow_any_instance_of(UserNotificationPreferenceService).to receive(:sms_enabled_for?).and_return(true)
      end

      it 'sends notification SMS' do
        # Phone number will be normalized from '1234567890' to '+11234567890'
        expect(mock_messages).to receive(:create).with(
          from: '+15551234567',
          to: '+11234567890',
          body: include('123 Test St')
        ).and_return(mock_message)

        result = service.send_notification_sms(user, 'transaction_status_updates', {
          property_address: '123 Test St',
          days_until_due: 3
        })

        expect(result[:success]).to be true
      end
    end

    context 'when user has no phone number' do
      before do
        # Remove the phone number association
        user.user_phone_numbers.destroy_all
      end

      it 'returns false' do
        result = service.send_notification_sms(user, 'transaction_status_updates', {})

        expect(result).to be false
      end
    end

    context 'when SMS is disabled for user' do
      before do
        allow_any_instance_of(UserNotificationPreferenceService).to receive(:sms_enabled_for?).and_return(false)
      end

      it 'returns false' do
        result = service.send_notification_sms(user, 'transaction_status_updates', {})

        expect(result).to be false
      end
    end
  end

  describe 'message building' do
    it 'builds transaction due date message' do
      message = service.send(:build_transaction_due_message, {
        property_address: '123 Test St',
        days_until_due: 3
      })

      expect(message).to include('Subi Alert')
      expect(message).to include('123 Test St')
      expect(message).to include('3 days')
    end

    it 'builds task completion message' do
      message = service.send(:build_task_completion_message, {
        task_name: 'Review Contract',
        completed_by: 'John Doe'
      })

      expect(message).to include('Subi Update')
      expect(message).to include('Review Contract')
      expect(message).to include('John Doe')
    end

    it 'builds document upload message' do
      message = service.send(:build_document_upload_message, {
        document_name: 'Purchase Agreement.pdf',
        uploaded_by: 'Jane Smith'
      })

      expect(message).to include('Subi Alert')
      expect(message).to include('Purchase Agreement.pdf')
      expect(message).to include('Jane Smith')
    end

    it 'builds team activity message' do
      message = service.send(:build_team_activity_message, {
        activity_type: 'task completion',
        team_name: 'Sales Team'
      })

      expect(message).to include('Subi Update')
      expect(message).to include('task completion')
      expect(message).to include('Sales Team')
    end
  end
end
