require 'rails_helper'

RSpec.describe PdfPageProcessor, type: :service do
  let(:service) { described_class.new }
  let(:mock_textract_service) { double('AwsTextractService') }
  let(:mock_file) { double('file', read: 'test content' + 'x' * 100, rewind: nil) }

  before do
    allow(AwsTextractService).to receive(:new).and_return(mock_textract_service)
  end

  describe '.available?' do
    context 'when AWS Textract is available' do
      before do
        allow(AwsTextractService).to receive(:available?).and_return(true)
      end

      it 'returns true' do
        expect(described_class.available?).to be true
      end
    end

    context 'when AWS Textract is not available' do
      before do
        allow(AwsTextractService).to receive(:available?).and_return(false)
      end

      it 'returns false' do
        expect(described_class.available?).to be false
      end
    end
  end

  describe '#extract_text_from_pdf_pages' do
    let(:pdf_content) { "%PDF-1.4\n%Some PDF content here" + "x" * 1000 }
    let(:pdf_file) { double('file', read: pdf_content, rewind: nil) }
    let(:mock_temp_file) { double('temp_file', path: '/tmp/test.pdf', close: nil, unlink: nil) }
    let(:mock_reader) { double('PDF::Reader', page_count: 2) }
    let(:mock_page_file) { double('page_file', close: nil, unlink: nil) }

    before do
      allow(service).to receive(:create_temp_file).and_return(mock_temp_file)
      allow(PDF::Reader).to receive(:new).and_return(mock_reader)
      allow(service).to receive(:create_single_page_pdf).and_return(mock_page_file)
      allow(mock_textract_service).to receive(:extract_text_from_document).and_return({
        text: 'Page text',
        confidence: 95.0,
        blocks: []
      })
    end

    it 'processes PDF pages successfully' do
      result = service.extract_text_from_pdf_pages(pdf_file)

      expect(result[:text]).to be_present
      expect(result[:confidence]).to be > 0
      expect(result[:method]).to eq('aws_textract_page_by_page')
      expect(result[:scanned]).to be true
      expect(result[:pages_processed]).to eq(2)
      expect(result[:total_pages]).to eq(2)
    end

    it 'handles non-PDF files' do
      non_pdf_file = double('file', read: 'not a pdf', rewind: nil)

      expect { service.extract_text_from_pdf_pages(non_pdf_file) }
        .to raise_error(StandardError, /File is not a valid PDF/)
    end

    it 'handles page processing errors gracefully' do
      # Mock process_single_page to raise an error for all pages
      allow(service).to receive(:process_single_page)
        .and_raise(StandardError, "Page processing failed")

      expect { service.extract_text_from_pdf_pages(pdf_file) }
        .to raise_error(StandardError, /No pages could be processed successfully/)
    end
  end

  describe 'private methods' do
    describe '#create_single_page_pdf' do
      let(:pdf_path) { '/tmp/test.pdf' }
      let(:mock_doc) { double('HexaPDF::Document', pages: double('pages', count: 2)) }
      let(:mock_page) { double('page') }
        let(:mock_new_doc) { double('new_doc', pages: double('pages', '<<': nil), import: mock_page, write: nil) }

      before do
        allow(HexaPDF::Document).to receive(:open).and_return(mock_doc)
        allow(HexaPDF::Document).to receive(:new).and_return(mock_new_doc)
        allow(mock_doc.pages).to receive(:[]).with(0).and_return(mock_page)
      end

      it 'creates single page PDF successfully' do
        result = service.send(:create_single_page_pdf, pdf_path, 1)

        expect(result).to be_present
      end

      it 'handles invalid page numbers' do
        allow(mock_doc.pages).to receive(:count).and_return(1)

        expect { service.send(:create_single_page_pdf, pdf_path, 5) }
          .to raise_error(StandardError, /Page 5 does not exist/)
      end
    end
  end
end
