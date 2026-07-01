require 'rails_helper'

RSpec.describe AwsTextractService, type: :service do
  let(:service) { described_class.new }
  let(:mock_file) { double('file', read: 'mock_file_content' + 'x' * 100, rewind: nil) }
  let(:mock_textract_client) { double('Aws::Textract::Client') }

  before do
    allow(Aws::Textract::Client).to receive(:new).and_return(mock_textract_client)
  end

  describe '.available?' do
    context 'when AWS credentials are present' do
      before do
        allow(Rails.application.credentials).to receive(:aws).and_return({
          access_key_id: 'test_key',
          secret_access_key: 'test_secret',
          region: 'us-east-1'
        })
      end

      it 'returns true' do
        expect(described_class.available?).to be true
      end
    end

    context 'when AWS credentials are missing' do
      before do
        allow(Rails.application.credentials).to receive(:aws).and_return(nil)
      end

      it 'returns false' do
        expect(described_class.available?).to be false
      end
    end

    context 'when AWS credentials are incomplete' do
      before do
        allow(Rails.application.credentials).to receive(:aws).and_return({
          access_key_id: 'test_key',
          secret_access_key: nil,
          region: 'us-east-1'
        })
      end

      it 'returns false' do
        expect(described_class.available?).to be false
      end
    end
  end

  describe '#extract_text_from_document' do
    let(:mock_response) do
      double('response', blocks: [
        double('block',
          block_type: 'LINE',
          text: 'Sample text line 1',
          confidence: 95.5,
          geometry: double('geometry', bounding_box: double('bounding_box', top: 0.1, left: 0.1))
        ),
        double('block',
          block_type: 'LINE',
          text: 'Sample text line 2',
          confidence: 98.2,
          geometry: double('geometry', bounding_box: double('bounding_box', top: 0.2, left: 0.1))
        )
      ])
    end

    before do
      allow(mock_textract_client).to receive(:detect_document_text).and_return(mock_response)
    end

    it 'extracts text from document successfully' do
      result = service.extract_text_from_document(mock_file)

      expect(result[:text]).to eq("Sample text line 1\nSample text line 2")
      expect(result[:confidence]).to eq(96.85)
      expect(result[:method]).to eq('aws_textract')
      expect(result[:scanned]).to be true
    end

    it 'handles empty blocks gracefully' do
      allow(mock_response).to receive(:blocks).and_return([])

      result = service.extract_text_from_document(mock_file)

      expect(result[:text]).to eq("")
      expect(result[:confidence]).to eq(0.0)
    end

    it 'handles AWS service errors' do
      allow(mock_textract_client).to receive(:detect_document_text)
        .and_raise(Aws::Textract::Errors::ServiceError.new(nil, "Service error"))

      expect { service.extract_text_from_document(mock_file) }
        .to raise_error(StandardError, /AWS Textract processing failed/)
    end

    it 'handles general errors' do
      allow(mock_textract_client).to receive(:detect_document_text)
        .and_raise(StandardError.new("General error"))

      expect { service.extract_text_from_document(mock_file) }
        .to raise_error(StandardError, /Document processing failed/)
    end
  end


  describe '#extract_text_from_document_pages' do
    let(:large_file) { double('file', read: 'x' * (11 * 1024 * 1024), rewind: nil) } # 11MB
    let(:mock_page_processor) { double('PdfPageProcessor') }
    let(:page_result) do
      {
        text: 'Page 1 text\n\nPage 2 text',
        confidence: 95.0,
        method: 'aws_textract_page_by_page',
        scanned: true,
        pages_processed: 2,
        total_pages: 2
      }
    end

    before do
      allow(PdfPageProcessor).to receive(:new).and_return(mock_page_processor)
      allow(mock_page_processor).to receive(:extract_text_from_pdf_pages).and_return(page_result)
    end

    it 'processes large files page by page successfully' do
      result = service.extract_text_from_document_pages(large_file)

      expect(result[:text]).to eq('Page 1 text\n\nPage 2 text')
      expect(result[:confidence]).to eq(95.0)
      expect(result[:method]).to eq('aws_textract_page_by_page')
      expect(result[:pages_processed]).to eq(2)
    end

    it 'handles page processing errors' do
      allow(mock_page_processor).to receive(:extract_text_from_pdf_pages)
        .and_raise(StandardError, "Page processing failed")

      expect { service.extract_text_from_document_pages(large_file) }
        .to raise_error(StandardError, /Page-by-page processing failed/)
    end
  end


  describe 'private methods' do
    describe '#validate_file_content' do
      it 'validates file content successfully' do
        content = "%PDF-1.4\n%Some PDF content here" + "x" * 100 # Make it large enough
        expect { service.send(:validate_file_content, content) }.not_to raise_error
      end

      it 'raises error for empty content' do
        expect { service.send(:validate_file_content, "") }.to raise_error(StandardError, /File content is empty/)
      end

      it 'raises error for nil content' do
        expect { service.send(:validate_file_content, nil) }.to raise_error(StandardError, /File content is empty/)
      end

      it 'raises error for content that is too large' do
        large_content = "x" * (11 * 1024 * 1024) # 11MB
        expect { service.send(:validate_file_content, large_content) }.to raise_error(StandardError, /exceeds AWS Textract limit/)
      end

      it 'raises error for content that is too small' do
        small_content = "x" * 5 # 5 bytes (below test minimum of 10)
        expect { service.send(:validate_file_content, small_content) }.to raise_error(StandardError, /too small to be a valid document/)
      end
    end

    describe '#read_file_content' do
      it 'reads file content and forces binary encoding' do
        mock_file = double('file', read: 'test content', rewind: nil)
        content = service.send(:read_file_content, mock_file)
        expect(content).to eq('test content')
        expect(content.encoding.name).to eq('ASCII-8BIT')
      end
    end

    describe '#extract_text_from_blocks' do
      let(:blocks) do
        [
          double('block',
            block_type: 'LINE',
            text: 'Line 1',
            geometry: double('geometry', bounding_box: double('bounding_box', top: 0.1, left: 0.1))
          ),
          double('block',
            block_type: 'WORD',
            text: 'Word',
            geometry: double('geometry', bounding_box: double('bounding_box', top: 0.1, left: 0.1))
          ),
          double('block',
            block_type: 'LINE',
            text: 'Line 2',
            geometry: double('geometry', bounding_box: double('bounding_box', top: 0.2, left: 0.1))
          )
        ]
      end

      it 'extracts only LINE blocks and sorts by position' do
        result = service.send(:extract_text_from_blocks, blocks)
        expect(result).to eq("Line 1\nLine 2")
      end

      it 'handles nil blocks' do
        result = service.send(:extract_text_from_blocks, nil)
        expect(result).to eq("")
      end

      it 'handles empty blocks' do
        result = service.send(:extract_text_from_blocks, [])
        expect(result).to eq("")
      end
    end

    describe '#calculate_average_confidence' do
      let(:blocks) do
        [
          double('block', block_type: 'LINE', confidence: 90.0),
          double('block', block_type: 'LINE', confidence: 95.0),
          double('block', block_type: 'WORD', confidence: 85.0) # Should be ignored
        ]
      end

      it 'calculates average confidence from LINE blocks only' do
        result = service.send(:calculate_average_confidence, blocks)
        expect(result).to eq(92.5)
      end

      it 'handles blocks without confidence' do
        blocks_without_confidence = [
          double('block', block_type: 'LINE', confidence: nil),
          double('block', block_type: 'LINE', confidence: 95.0)
        ]

        result = service.send(:calculate_average_confidence, blocks_without_confidence)
        expect(result).to eq(95.0)
      end

      it 'returns 0.0 for empty blocks' do
        result = service.send(:calculate_average_confidence, [])
        expect(result).to eq(0.0)
      end
    end
  end
end
