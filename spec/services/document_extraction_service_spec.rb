require 'rails_helper'

RSpec.describe DocumentExtractionService do
  let(:service) { DocumentExtractionService.new }

  describe '#extract_text' do
    context 'with text file' do
      let(:file) { fixture_file_upload(Rails.root.join('spec', 'fixtures', 'files', 'test.txt'), 'text/plain') }

      it 'extracts text from text file' do
        result = service.extract_text(file)

        expect(result[:text]).to be_present
        expect(result[:scanned]).to be false
        expect(result[:method]).to eq('text')
      end
    end

    context 'with PDF file' do
      let(:file) { fixture_file_upload(Rails.root.join('spec', 'fixtures', 'files', 'test.pdf'), 'application/pdf') }

      it 'handles malformed PDF gracefully' do
        # Mock AWS Textract as unavailable for this test
        allow(AwsTextractService).to receive(:available?).and_return(false)

        # Mock extraction methods to fail (simulating malformed PDF)
        # This will cause extraction to return empty text, triggering OCR fallback
        allow_any_instance_of(DocumentExtractionService).to receive(:extract_text_with_advanced_tools).and_return("")

        # The test.pdf fixture is malformed, so it should fall back to Textract
        # Since AWS is not available in tests, it should raise an error
        expect {
          service.extract_text(file)
        }.to raise_error(StandardError, /PDF extraction failed and AWS Textract not available/)
      end
    end

    context 'with unsupported file type' do
      let(:file) { fixture_file_upload(Rails.root.join('spec', 'fixtures', 'files', 'test.txt'), 'application/octet-stream') }

      it 'falls back to PDF extraction' do
        expect {
          service.extract_text(file)
        }.to raise_error(StandardError)
      end
    end
  end

  describe 'AWS availability check' do
    before do
      allow(Rails.application.credentials).to receive(:aws).and_return(nil)
    end

    it 'returns false when AWS credentials are not available' do
      expect(service.send(:aws_credentials_available?)).to be false
    end
  end

  describe 'AWS Textract integration' do
    let(:mock_textract_service) { double('AwsTextractService') }
    let(:file) { fixture_file_upload(Rails.root.join('spec', 'fixtures', 'files', 'test.pdf'), 'application/pdf') }

    before do
      allow(AwsTextractService).to receive(:new).and_return(mock_textract_service)
      allow(AwsTextractService).to receive(:available?).and_return(true)
    end

    context 'when AWS Textract is available' do
      it 'uses AWS Textract for PDF extraction when pdf-reader fails' do
        textract_result = {
          text: 'Extracted text from AWS Textract',
          confidence: 95.5,
          method: 'aws_textract',
          scanned: true
        }

        allow(mock_textract_service).to receive(:extract_text_from_document).and_return(textract_result)

        result = service.extract_text(file)

        expect(result[:text]).to eq('Extracted text from AWS Textract')
        expect(result[:confidence]).to eq(95.5)
        expect(result[:method]).to eq('aws_textract')
        expect(result[:scanned]).to be true
      end

      it 'handles AWS Textract errors gracefully' do
        allow(mock_textract_service).to receive(:extract_text_from_document)
          .and_raise(StandardError.new('AWS Textract error'))

        expect {
          service.extract_text(file)
        }.to raise_error(StandardError, /OCR extraction failed/)
      end
    end

    context 'when AWS Textract is not available' do
      before do
        allow(AwsTextractService).to receive(:available?).and_return(false)
      end

      it 'raises error when pdf-reader fails and AWS is not available' do
        # Mock extraction methods to fail (simulating malformed PDF)
        # This will cause extraction to return empty text, triggering OCR fallback
        allow_any_instance_of(DocumentExtractionService).to receive(:extract_text_with_advanced_tools).and_return("")

        expect {
          service.extract_text(file)
        }.to raise_error(StandardError, /PDF extraction failed and AWS Textract not available/)
      end
    end
  end
end
