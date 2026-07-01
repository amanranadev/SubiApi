# frozen_string_literal: true

require "rails_helper"

RSpec.describe DocumentProcessorJob, type: :job do
  let(:user) { create(:user) }
  let(:user_upload) { create(:user_upload, user: user) }

  before do
    allow_any_instance_of(User).to receive(:send_welcome_email)
    allow(Rails.logger).to receive(:info)
    allow(Rails.logger).to receive(:warn)
    allow(Rails.logger).to receive(:error)
    allow(JobNotificationService).to receive(:broadcast_job_started)
    allow(JobNotificationService).to receive(:broadcast_job_progress)
    allow(JobNotificationService).to receive(:broadcast_job_completed)
    allow(JobNotificationService).to receive(:broadcast_job_failed)
  end

  describe "retry and discard behavior" do
    context "when DocumentProcessorService raises ProcessingError (transient)" do
      it "retries the job up to 3 times then calls handle_final_failure and marks upload failed" do
        call_count = 0
        allow_any_instance_of(DocumentProcessorService).to receive(:process) do
          call_count += 1
          raise DocumentProcessorService::ProcessingError, "Connection failed (attempt #{call_count})"
        end

        perform_enqueued_jobs do
          described_class.perform_later(user_upload.id, {})
        end

        expect(call_count).to eq(3), "Job should be attempted 3 times (ActiveJob retries)"
        user_upload.reload
        expect(user_upload.ai_processing_status).to eq("failed")
        expect(user_upload.ai_processing_error_message).to match(/Connection failed/)
      end
    end

    context "when DocumentProcessorService raises PermanentError" do
      it "discards immediately (no retry) and calls handle_final_failure once" do
        call_count = 0
        allow_any_instance_of(DocumentProcessorService).to receive(:process) do
          call_count += 1
          raise DocumentProcessorService::PermanentError, "Bad request: invalid document"
        end

        perform_enqueued_jobs do
          described_class.perform_later(user_upload.id, {})
        end

        expect(call_count).to eq(1), "Job should not retry on PermanentError"
        user_upload.reload
        expect(user_upload.ai_processing_status).to eq("failed")
        expect(user_upload.ai_processing_error_message).to match(/Bad request/)
      end
    end

    context "when processing succeeds" do
      it "caches result and does not mark as failed" do
        result = { "transaction_data" => "ok" }
        allow_any_instance_of(DocumentProcessorService).to receive(:process).and_return(result)

        perform_enqueued_jobs do
          described_class.perform_later(user_upload.id, {})
        end

        user_upload.reload
        expect(user_upload.ai_processing_status).to eq("completed")
        expect(user_upload.ai_processing_result).to eq(result)
        expect(user_upload.ai_processing_error_message).to be_blank
      end
    end
  end
end
