require 'rails_helper'

RSpec.describe ProblemReportNotification, type: :notification do
  let(:user) { create(:user) }
  let(:valid_webhook_url) { 'https://hooks.slack.com/services/TEST/WEBHOOK/URL' }
  let(:notification_params) do
    {
      user: user,
      description: 'Test problem description',
      form_data: { field1: 'value1' },
      ai_result: { result: 'test result' },
      extracted_text: { text: 'extracted text' }
    }
  end

  before do
    allow_any_instance_of(User).to receive(:send_welcome_email)
  end

  describe '#message' do
    it 'builds a message with user and description' do
      notification = ProblemReportNotification.with(notification_params)

      message = notification.message

      expect(message).to include('Problem reported by user!')
      expect(message).to include(user.name || user.email)
      expect(message).to include('Test problem description')
    end

    it 'handles missing user gracefully' do
      notification = ProblemReportNotification.with(
        notification_params.merge(user: nil)
      )

      message = notification.message

      expect(message).to include('Unknown User')
    end

    it 'handles missing description gracefully' do
      notification = ProblemReportNotification.with(
        notification_params.merge(description: nil)
      )

      message = notification.message

      expect(message).to include('No description provided')
    end
  end

  describe 'delivery' do
    before do
      allow(ENV).to receive(:[]).and_call_original
      allow(ENV).to receive(:[]).with('SLACK_WEBHOOK_URL_REPORTED').and_return(valid_webhook_url)
    end

    context 'when webhook URL is configured' do
      it 'delivers notification via Slack' do
        stub_request(:post, valid_webhook_url)
          .to_return(status: 200, body: 'ok')

        perform_enqueued_jobs do
          ProblemReportNotification.with(notification_params).deliver_later(user)
        end

        expect(WebMock).to have_requested(:post, valid_webhook_url).at_least_times(1)
      end

      it 'sends multiple messages for data files' do
        stub_request(:post, valid_webhook_url)
          .to_return(status: 200, body: 'ok')

        perform_enqueued_jobs do
          ProblemReportNotification.with(notification_params).deliver_later(user)
        end

        expect(WebMock).to have_requested(:post, valid_webhook_url).at_least_times(4)
      end
    end

    context 'when webhook URL is not configured' do
      before do
        allow(ENV).to receive(:[]).with('SLACK_WEBHOOK_URL_REPORTED').and_return(nil)
      end

      it 'does not attempt to send notification' do
        perform_enqueued_jobs do
          ProblemReportNotification.with(notification_params).deliver_later(user)
        end

        expect(WebMock).not_to have_requested(:post, valid_webhook_url)
      end
    end
  end
end
