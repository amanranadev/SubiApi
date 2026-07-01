require 'rails_helper'

RSpec.describe AiDocumentAnalysisJob, type: :job do
  let(:user) { create(:user) }
  let(:user_upload) { create(:user_upload, user: user) }
  let(:metadata) { {} }

  before do
    allow_any_instance_of(User).to receive(:send_welcome_email)
    # Clear email deliveries before each test
    ActionMailer::Base.deliveries.clear
    # Set up extraction to be cached (required for AI analysis)
    user_upload.update!(
      extraction_status: :extracted,
      extracted_text: 'Sample document text',
      extraction_cached_at: Time.current
    )
    # Mock Ai::AiService to avoid HTTP requests during initialization
    ai_service_mock = double('Ai::AiService')
    allow(ai_service_mock).to receive(:analyze_text_content).and_return({})
    allow(Ai::AiService).to receive(:new).and_return(ai_service_mock)
  end

  describe '#perform' do
    context 'when processing starts' do
      let!(:preference) do
        create(:user_notification_preference_v2,
               user: user,
               notification_type: 'transaction_status_updates',
               email_enabled: true,
               frequency: 'realTime')
      end

      it 'does not raise ArgumentError when sending notification' do
        expect do
          perform_enqueued_jobs do
            described_class.perform_now(user_upload.id, metadata)
          end
        end.not_to raise_error
      end

      it 'does not raise NameError when sending notification' do
        expect do
          perform_enqueued_jobs do
            described_class.perform_now(user_upload.id, metadata)
          end
        end.not_to raise_error
      end
    end

    context 'when processing completes' do
      let!(:preference) do
        create(:user_notification_preference_v2,
               user: user,
               notification_type: 'transaction_status_updates',
               email_enabled: true,
               frequency: 'realTime')
      end

      it 'does not raise ArgumentError when sending notification' do
        expect do
          perform_enqueued_jobs do
            described_class.perform_now(user_upload.id, metadata)
          end
        end.not_to raise_error
      end

      it 'does not raise NameError when sending notification' do
        expect do
          perform_enqueued_jobs do
            described_class.perform_now(user_upload.id, metadata)
          end
        end.not_to raise_error
      end
    end

    context 'when user has notifications disabled' do
      let!(:preference) do
        create(:user_notification_preference_v2,
               user: user,
               notification_type: 'transaction_status_updates',
               email_enabled: false,
               sms_enabled: false,
               in_app_enabled: false)
      end

      it 'does not send notifications' do
        expect do
          perform_enqueued_jobs do
            described_class.perform_now(user_upload.id, metadata)
          end
        end.not_to change { ActionMailer::Base.deliveries.count }
      end
    end

    context 'when extraction is not cached' do
      before do
        user_upload.update!(
          extraction_status: :pending,
          extracted_text: nil,
          extraction_cached_at: nil
        )
      end

      it 'raises StandardError about extraction requirement' do
        expect do
          described_class.perform_now(user_upload.id, metadata)
        end.to raise_error(StandardError, 'Document text must be extracted before AI analysis. Please run DocumentExtractionJob first.')
      end
    end
  end
end
