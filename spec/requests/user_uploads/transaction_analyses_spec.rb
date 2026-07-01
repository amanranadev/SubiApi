require 'rails_helper'
require 'swagger_helper'

RSpec.describe "UserUploads::TransactionAnalyses", type: :request do
  let(:user) { create(:user) }
  let(:user_upload) { create(:user_upload, user: user) }
  let(:headers) { { "Authorization" => "Bearer #{user.generate_jwt}" } }
  let(:sample_ai_result) do
    {
      'property_address' => '123 Main St',
      'transaction_type' => 'PURCHASE',
      'parties' => {
        'buyers' => [ 'John Doe' ],
        'sellers' => [ 'Jane Smith' ]
      }
    }
  end

  before do
    user_upload.file.attach(
      io: StringIO.new('mock pdf content'),
      filename: 'test_document.pdf',
      content_type: 'application/pdf'
    )
  end

  path '/user_uploads/{user_upload_id}/transaction_analysis' do
    parameter name: 'user_upload_id', in: :path, type: :string, description: 'User Upload ID'

    get('Get Transaction Analysis') do
      tags 'AI Document Analysis'
      description 'Get AI analysis results for an uploaded document'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'analysis found') do
        schema type: :object,
               properties: {
                 success: { type: :boolean, example: true },
                 status: { type: :integer, example: 200 },
                 transactionData: {
                   type: :object,
                   properties: {
                     property_address: { type: :string, example: '123 Main St' },
                     transaction_type: { type: :string, example: 'PURCHASE' },
                     parties: {
                       type: :object,
                       properties: {
                         buyers: { type: :array, items: { type: :string } },
                         sellers: { type: :array, items: { type: :string } }
                       }
                     },
                     contract_date: { type: :string, format: :date },
                     closing_date: { type: :string, format: :date },
                     purchase_price: { type: :number }
                   }
                 },
                 cached: { type: :boolean, description: 'Whether result was cached' },
                 processing_time_ms: { type: :integer }
               }

        let(:user_upload_id) { user_upload.id }
        let(:Authorization) { headers['Authorization'] }

        before do
          user_upload.cache_ai_processing_result!(sample_ai_result)
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['success']).to be true
          expect(data['transactionData']).to eq(sample_ai_result)
          expect(data['cached']).to be true
        end
      end

      response(404, 'no analysis found') do
        schema type: :object,
               properties: {
                 success: { type: :boolean, example: false },
                 status: { type: :integer, example: 404 },
                 message: { type: :string, example: 'No analysis found. Use POST to start analysis.' }
               }

        let(:user_upload_id) { user_upload.id }
        let(:Authorization) { headers['Authorization'] }

        before do
          # Set up extraction as complete so it passes the extracted? check
          # and falls through to the 404 response
          user_upload.update!(extraction_status: :extracted)
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['success']).to be false
          expect(data['message']).to eq('No analysis found. Use POST to start analysis.')
        end
      end

      response(200, 'analysis in progress') do
        schema type: :object,
               properties: {
                 success: { type: :boolean, example: true },
                 status: { type: :integer, example: 202 },
                 message: { type: :string, example: 'Analysis in progress. Check back later.' },
                 processing_status: { type: :string, example: 'processing' }
               }

        let(:user_upload_id) { user_upload.id }
        let(:Authorization) { headers['Authorization'] }

        before do
          user_upload.update!(ai_processing_status: 'processing')
        end

        run_test!
      end
    end

    post('Start Transaction Analysis') do
      tags 'AI Document Analysis'
      description 'Start AI analysis of uploaded document using Google Gemini'
      security [ { bearerAuth: [] } ]
      produces 'application/json'

      response(200, 'analysis started') do
        schema type: :object,
               properties: {
                 success: { type: :boolean, example: true },
                 status: { type: :integer, example: 202 },
                 message: { type: :string, example: 'Analysis started. This may take a few moments.' },
                 job_id: { type: :string, description: 'Background job ID for tracking' }
               }

        let(:user_upload_id) { user_upload.id }
        let(:Authorization) { headers['Authorization'] }

        before do
          # Set up extracted text so AI analysis can be queued
          user_upload.update!(
            extracted_text: "Sample extracted text from document",
            extraction_cached_at: Time.current,
            extraction_status: :extracted
          )
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['success']).to be true
          expect(data['message']).to include('Document analysis has been queued')
        end
      end

      response(200, 'cached result returned') do
        schema type: :object,
               properties: {
                 success: { type: :boolean, example: true },
                 status: { type: :integer, example: 200 },
                 transactionData: { type: :object },
                 cached: { type: :boolean, example: true },
                 message: { type: :string, example: 'Returning cached analysis result' }
               }

        let(:user_upload_id) { user_upload.id }
        let(:Authorization) { headers['Authorization'] }

        before do
          user_upload.cache_ai_processing_result!(sample_ai_result)
        end

        run_test!
      end

      response(404, 'file not found') do
        schema type: :object,
               properties: {
                 error: { type: :string, example: 'File not found' }
               }

        let(:user_upload_id) { create(:user_upload, :without_file, user: user).id }
        let(:Authorization) { headers['Authorization'] }

        run_test!
      end
    end
  end

  describe 'GET /user_uploads/:user_upload_id/transaction_analysis' do
    context 'when AI processing is currently in progress' do
      before do
        user_upload.mark_ai_processing_in_progress!
      end

      it 'returns processing status' do
        expect(user_upload.processing?).to be true

        get "/user_uploads/#{user_upload.id}/transaction_analysis", headers: headers

        expect(response).to have_http_status(200)
        expect(json['success']).to be true
        expect(json['status']).to eq(202)
        expect(json['message']).to include('Analysis is currently being processed')
        expect(json['processing']).to be true
      end
    end

    # Race condition: extraction complete but AI job not yet started
    context 'when extraction is complete but AI job has not started yet' do
      before do
        user_upload.update!(
          extraction_status: :extracted,
          extracted_text: 'Sample extracted text from document',
          extraction_cached_at: Time.current,
          ai_processing_status: :not_processed
        )
      end

      it 'returns 202 processing status' do
        expect(user_upload.extracted?).to be true
        expect(user_upload.extraction_cached?).to be true
        expect(user_upload.processing?).to be false
        expect(user_upload.ai_processing_cached?).to be false
        expect(user_upload.ready_for_ai_analysis?).to be true

        get "/user_uploads/#{user_upload.id}/transaction_analysis", headers: headers

        expect(response).to have_http_status(200)
        expect(json['success']).to be true
        expect(json['status']).to eq(202)
        expect(json['processing']).to be true
      end
    end

    context 'when user upload does not exist' do
      it 'returns not found error' do
        get "/user_uploads/non-existent-id/transaction_analysis", headers: headers

        expect(response).to have_http_status(404)
        expect(json['error']).to eq('File not found')
      end
    end

    context 'when user upload belongs to another user' do
      let(:other_user) { create(:user) }
      let(:other_user_upload) { create(:user_upload, user: other_user) }

      before do
        other_user_upload.file.attach(
          io: StringIO.new('mock pdf content'),
          filename: 'test_document.pdf',
          content_type: 'application/pdf'
        )
      end

      it 'returns not found error' do
        get "/user_uploads/#{other_user_upload.id}/transaction_analysis", headers: headers

        expect(response).to have_http_status(404)
        expect(json['error']).to eq('File not found')
      end
    end

    context 'when user upload has no attached file' do
      let(:user_upload_without_file) { create(:user_upload, :without_file, user: user) }

      it 'returns not found error' do
        get "/user_uploads/#{user_upload_without_file.id}/transaction_analysis", headers: headers

        expect(response).to have_http_status(404)
        expect(json['error']).to eq('File not found')
      end
    end

    it 'returns unauthorized without valid token' do
      get "/user_uploads/#{user_upload.id}/transaction_analysis"
      expect(response).to have_http_status(401)
    end
  end

  describe 'POST /user_uploads/:user_upload_id/transaction_analysis' do
    context 'when user upload has no cached AI processing result' do
      it 'queues background job for processing' do
        # Set up extracted text so AI analysis can be queued
        user_upload.update!(
          extracted_text: "Sample extracted text from document",
          extraction_cached_at: Time.current,
          extraction_status: :extracted
        )

        expect(user_upload.ai_processing_cached?).to be false
        expect(user_upload.ai_processing_status).to eq('not_processed')
        expect(user_upload.can_queue_ai_analysis?).to be true

        # Expect background job to be enqueued
        expect {
          post "/user_uploads/#{user_upload.id}/transaction_analysis", headers: headers
        }.to have_enqueued_job(AiDocumentAnalysisJob).with(user_upload.id)

        expect(response).to have_http_status(200)
        expect(json['success']).to be true
        expect(json['status']).to eq(202)
        expect(json['message']).to include('Document analysis has been queued')
        expect(json['processing']).to be true
        expect(json['job_id']).to be_present
        expect(json['user_upload_id']).to eq(user_upload.id)

        # Status remains 'not_processed' until job actually starts executing
        user_upload.reload
        expect(user_upload.ai_processing_status).to eq('not_processed')
      end
    end

    context 'when user upload has cached AI processing result' do
      before do
        user_upload.cache_ai_processing_result!(sample_ai_result)
      end

      it 'returns cached result immediately without processing' do
        # Ensure no background job is enqueued
        expect {
          post "/user_uploads/#{user_upload.id}/transaction_analysis", headers: headers
        }.not_to have_enqueued_job(AiDocumentAnalysisJob)

        expect(user_upload.ai_processing_cached?).to be true

        expect(response).to have_http_status(200)
        expect(json['success']).to be true
        expect(json['status']).to eq(200)
        expect(json['transactionData']).to eq(sample_ai_result)
        expect(json['cached']).to be true
      end
    end

    context 'when AI processing is currently in progress' do
      before do
        user_upload.mark_ai_processing_in_progress!
      end

      it 'returns processing status without starting new analysis' do
        # Ensure no new background job is enqueued
        expect {
          post "/user_uploads/#{user_upload.id}/transaction_analysis", headers: headers
        }.not_to have_enqueued_job(AiDocumentAnalysisJob)

        expect(user_upload.processing?).to be true

        expect(response).to have_http_status(200)
        expect(json['success']).to be true
        expect(json['status']).to eq(202)
        expect(json['message']).to include('Analysis is already being processed')
        expect(json['processing']).to be true
      end
    end

    context 'when AI processing fails in background job' do
      it 'job fails but endpoint succeeds in queuing' do
        # Set up extracted text so AI analysis can be queued
        user_upload.update!(
          extracted_text: "Sample extracted text from document",
          extraction_cached_at: Time.current,
          extraction_status: :extracted
        )

        expect(user_upload.ai_processing_status).to eq('not_processed')

        # Mock the job to simulate failure
        allow(AiDocumentAnalysisJob).to receive(:perform_later).and_raise(StandardError.new('Job queue error'))

        post "/user_uploads/#{user_upload.id}/transaction_analysis", headers: headers

        expect(response).to have_http_status(500)
        # The controller rescues StandardError, so this will happen
        user_upload.reload
        expect(user_upload.ai_processing_status).to eq('not_processed')
      end
    end

    context 'when user upload does not exist' do
      it 'returns not found error' do
        post "/user_uploads/non-existent-id/transaction_analysis", headers: headers

        expect(response).to have_http_status(404)
        expect(json['error']).to eq('File not found')
      end
    end

    context 'when user upload belongs to another user' do
      let(:other_user) { create(:user) }
      let(:other_user_upload) { create(:user_upload, user: other_user) }

      before do
        other_user_upload.file.attach(
          io: StringIO.new('mock pdf content'),
          filename: 'test_document.pdf',
          content_type: 'application/pdf'
        )
      end

      it 'returns not found error' do
        post "/user_uploads/#{other_user_upload.id}/transaction_analysis", headers: headers

        expect(response).to have_http_status(404)
        expect(json['error']).to eq('File not found')
      end
    end

    context 'when user upload has no attached file' do
      let(:user_upload_without_file) { create(:user_upload, :without_file, user: user) }

      it 'returns not found error' do
        post "/user_uploads/#{user_upload_without_file.id}/transaction_analysis", headers: headers

        expect(response).to have_http_status(404)
        expect(json['error']).to eq('File not found')
      end
    end

    it 'returns unauthorized without valid token' do
      post "/user_uploads/#{user_upload.id}/transaction_analysis"
      expect(response).to have_http_status(401)
    end

    context 'AI processing workflow integration test' do
      it 'demonstrates complete async processing workflow' do
        # Set up extracted text so AI analysis can be queued
        user_upload.update!(
          extracted_text: "Sample extracted text from document",
          extraction_cached_at: Time.current,
          extraction_status: :extracted
        )

        expect(user_upload.ai_processing_status).to eq('not_processed')
        expect(user_upload.ai_processing_cached?).to be false
        expect(user_upload.cached_ai_processing_result).to be_nil
        expect(user_upload.extraction_cached?).to be true

        # GET returns 202 when extraction done but AI not started
        get "/user_uploads/#{user_upload.id}/transaction_analysis", headers: headers
        expect(response).to have_http_status(200)
        expect(json['success']).to be true
        expect(json['status']).to eq(202)
        expect(json['processing']).to be true

        # POST queues background job
        expect {
          post "/user_uploads/#{user_upload.id}/transaction_analysis", headers: headers
        }.to have_enqueued_job(AiDocumentAnalysisJob).with(user_upload.id)

        expect(response).to have_http_status(200)
        expect(json['processing']).to be true
        expect(json['job_id']).to be_present

        user_upload.reload
        expect(user_upload.ai_processing_status).to eq('not_processed')

        # Simulate job starting
        user_upload.mark_ai_processing_in_progress!

        # Second POST while processing should not queue another job
        expect {
          post "/user_uploads/#{user_upload.id}/transaction_analysis", headers: headers
        }.not_to have_enqueued_job(AiDocumentAnalysisJob)

        expect(response).to have_http_status(200)
        expect(json['message']).to include('Analysis is already being processed')

        get "/user_uploads/#{user_upload.id}/transaction_analysis", headers: headers
        expect(response).to have_http_status(200)
        expect(json['processing']).to be true

        # Simulate job completion
        user_upload.cache_ai_processing_result!(sample_ai_result)

        # GET returns cached result
        get "/user_uploads/#{user_upload.id}/transaction_analysis", headers: headers
        expect(response).to have_http_status(200)
        expect(json['transactionData']).to eq(sample_ai_result)
        expect(json['cached']).to be true

        # POST also returns cached result without queuing new job
        expect {
          post "/user_uploads/#{user_upload.id}/transaction_analysis", headers: headers
        }.not_to have_enqueued_job(AiDocumentAnalysisJob)

        expect(response).to have_http_status(200)
        expect(json['transactionData']).to eq(sample_ai_result)
        expect(json['cached']).to be true
      end
    end
  end
end
