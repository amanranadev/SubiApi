require 'rails_helper'

RSpec.describe DocumentExtractionJob, type: :job do
  let(:user) { create(:user) }
  let(:user_upload) { create(:user_upload, user: user) }
  let(:file) { fixture_file_upload(Rails.root.join('spec', 'fixtures', 'files', 'test.txt'), 'text/plain') }

  before do
    user_upload.file.attach(file)
  end

  describe '#perform' do
    it 'extracts text from uploaded file' do
      expect {
        DocumentExtractionJob.perform_now(user_upload.id)
      }.to change { user_upload.reload.extraction_status }.from('pending').to('extracted')
    end

    it 'caches extracted text' do
      DocumentExtractionJob.perform_now(user_upload.id)
      user_upload.reload

      expect(user_upload.extracted_text).to be_present
      expect(user_upload.extraction_cached_at).to be_present
      expect(user_upload.scanned).to be false
    end

    it 'marks extraction as failed when file is not attached' do
      user_upload.file.detach

      expect {
        DocumentExtractionJob.perform_now(user_upload.id)
      }.to raise_error(StandardError, "File not found")

      expect(user_upload.reload.extraction_status).to eq('extraction_failed')
    end

    it 'returns cached results when extraction already completed' do
      # First extraction
      DocumentExtractionJob.perform_now(user_upload.id)

      # Second extraction should return cached results
      expect {
        DocumentExtractionJob.perform_now(user_upload.id)
      }.not_to change { user_upload.reload.extraction_cached_at }
    end

    it 'automatically queues AI analysis job after successful extraction' do
      # Mock the AI job to verify it gets queued and return a mock job object
      mock_job = double('job', job_id: 'test-job-id')
      expect(AiDocumentAnalysisJob).to receive(:perform_later).with(user_upload.id).and_return(mock_job)

      DocumentExtractionJob.perform_now(user_upload.id)
    end

    it 'does not queue AI analysis job if already in progress' do
      # Set AI processing to already in progress
      user_upload.update!(ai_processing_status: :processing)

      # Mock the AI job to verify it does NOT get queued
      expect(AiDocumentAnalysisJob).not_to receive(:perform_later)

      DocumentExtractionJob.perform_now(user_upload.id)
    end
  end
end
