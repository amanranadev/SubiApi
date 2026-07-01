require 'rails_helper'

RSpec.describe PsaProcessingStartedNotification, type: :notification do
  let(:user) { create(:user, email: 'test@example.com', name: 'Test User') }
  let(:user_upload) { create(:user_upload, user: user) }
  let(:notification_params) do
    {
      recipient: user,
      user: user,
      user_upload_id: user_upload.id,
      filename: user_upload.file.filename.to_s
    }
  end

  before do
    allow_any_instance_of(User).to receive(:send_welcome_email)
    ActionMailer::Base.deliveries.clear
  end

  describe '#message' do
    it 'builds a message with filename' do
      notification = described_class.with(notification_params)

      message = notification.message

      expect(message).to include('File processing has started')
      expect(message).to include(user_upload.file.filename.to_s)
      expect(message).to include("We'll notify you when it's complete")
    end

    it 'handles missing filename gracefully' do
      notification = described_class.with(
        notification_params.merge(filename: nil)
      )

      message = notification.message

      expect(message).to include('your document')
    end
  end

  describe '#email_notifications_enabled?' do
    context 'when user has email enabled for transaction_status_updates' do
      let!(:preference) do
        create(:user_notification_preference_v2,
               user: user,
               notification_type: 'transaction_status_updates',
               email_enabled: true)
      end

      it 'returns true when called with argument (as Noticed does)' do
        notification = described_class.with(notification_params)
        notification.save! # Save to ensure params are accessible
        result = notification.email_notifications_enabled?(:email)

        expect(result).to be true
      end

      it 'returns true when called without argument' do
        notification = described_class.with(notification_params)
        notification.save! # Save to ensure params are accessible
        result = notification.email_notifications_enabled?

        expect(result).to be true
      end
    end

    context 'when user has email disabled' do
      let!(:preference) do
        create(:user_notification_preference_v2,
               user: user,
               notification_type: 'transaction_status_updates',
               email_enabled: false)
      end

      it 'returns false' do
        notification = described_class.with(notification_params)
        notification.save! # Save to ensure params are accessible
        result = notification.email_notifications_enabled?(:email)

        expect(result).to be false
      end
    end

    context 'when user has no preference (defaults to enabled)' do
      it 'returns true' do
        notification = described_class.with(notification_params)
        notification.save! # Save to ensure params are accessible
        result = notification.email_notifications_enabled?(:email)

        expect(result).to be true
      end
    end

    context 'when recipient is not available' do
      it 'uses params[:user] as fallback' do
        notification = described_class.with(
          notification_params.merge(recipient: nil)
        )
        notification.save! # Save to ensure params are accessible
        result = notification.email_notifications_enabled?(:email)

        expect(result).to be true
      end
    end
  end

  describe '#sms_notifications_enabled?' do
    context 'when user has SMS enabled' do
      let!(:preference) do
        create(:user_notification_preference_v2,
               user: user,
               notification_type: 'transaction_status_updates',
               sms_enabled: true)
      end

      it 'returns true when called with argument (as Noticed does)' do
        notification = described_class.with(notification_params)
        notification.save! # Save to ensure params are accessible
        result = notification.sms_notifications_enabled?(:sms)

        expect(result).to be true
      end
    end

    context 'when user has SMS disabled' do
      let!(:preference) do
        create(:user_notification_preference_v2,
               user: user,
               notification_type: 'transaction_status_updates',
               sms_enabled: false)
      end

      it 'returns false' do
        notification = described_class.with(notification_params)
        notification.save! # Save to ensure params are accessible
        result = notification.sms_notifications_enabled?(:sms)

        expect(result).to be false
      end
    end
  end

  describe '#in_app_notifications_enabled?' do
    context 'when user has in-app enabled' do
      let!(:preference) do
        create(:user_notification_preference_v2,
               user: user,
               notification_type: 'transaction_status_updates',
               in_app_enabled: true)
      end

      it 'returns true when called with argument (as Noticed does)' do
        notification = described_class.with(notification_params)
        notification.save! # Save to ensure params are accessible
        result = notification.in_app_notifications_enabled?(:database)

        expect(result).to be true
      end
    end
  end
end
