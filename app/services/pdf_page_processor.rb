require "pdf-reader"
require "hexapdf"
require "tempfile"

class PdfPageProcessor
  def initialize
    @textract_service = AwsTextractService.new
  end

  def extract_text_from_pdf_pages(file)
    begin
      file_content = read_file_content(file)

      # Check if this is a PDF file
      unless file_content.start_with?("%PDF")
        raise StandardError, "File is not a valid PDF"
      end

      Rails.logger.info("Processing PDF page by page - Size: #{file_content.bytesize} bytes")

      # Create a temporary file for PDF processing
      temp_file = create_temp_file(file_content)

      begin
        # Get PDF page count
        reader = PDF::Reader.new(temp_file.path)
        total_pages = reader.page_count

        Rails.logger.info("PDF has #{total_pages} pages, processing each page individually")

        all_text = []
        all_blocks = []
        total_confidence = 0.0
        processed_pages = 0

        # Process each page individually
        (1..total_pages).each do |page_num|
          Rails.logger.info("Processing page #{page_num}/#{total_pages}")

          begin
            page_result = process_single_page(temp_file.path, page_num)

            if page_result[:text].present?
              all_text << page_result[:text]
              all_blocks.concat(page_result[:blocks] || [])
              total_confidence += page_result[:confidence] || 0.0
              processed_pages += 1
            end

            Rails.logger.info("Page #{page_num} processed - Text length: #{page_result[:text]&.length || 0} characters")

          rescue StandardError => page_error
            Rails.logger.warn("Failed to process page #{page_num}: #{page_error.message}")
            # Continue processing other pages even if one fails
          end
        end

        # Ensure we have at least some content before proceeding
        if processed_pages == 0
          raise StandardError, "No pages could be processed successfully"
        end

        # Calculate average confidence
        average_confidence = processed_pages > 0 ? (total_confidence / processed_pages) : 0.0

        Rails.logger.info("PDF processing completed - #{processed_pages}/#{total_pages} pages processed successfully")
        Rails.logger.info("Total extracted text length: #{all_text.join.length} characters")
        Rails.logger.info("Average confidence: #{average_confidence.round(2)}%")

        {
          text: all_text.join("\n\n"),
          confidence: average_confidence,
          method: "aws_textract_page_by_page",
          scanned: true,
          pages_processed: processed_pages,
          total_pages: total_pages
        }

      ensure
        # Clean up temporary file
        temp_file.close
        temp_file.unlink
      end

    rescue => e
      Rails.logger.error("PDF page processing failed: #{e.message}")
      raise StandardError, "PDF page processing failed: #{e.message}"
    end
  end

  def self.available?
    AwsTextractService.available?
  end

  private

  def read_file_content(file)
    content = nil

    if file.respond_to?(:read)
      file.rewind if file.respond_to?(:rewind)
      content = file.read
    elsif file.respond_to?(:path) && File.exist?(file.path)
      content = File.read(file.path)
    else
      raise StandardError, "Cannot read file content"
    end

    # Ensure we have binary content
    content.force_encoding("BINARY") if content.respond_to?(:force_encoding)
    content
  end

  def create_temp_file(content)
    temp_file = Tempfile.new([ "pdf_pages", ".pdf" ])
    temp_file.binmode
    temp_file.write(content)
    temp_file.rewind
    temp_file
  end

  def process_single_page(pdf_path, page_number)
    begin
      # Create a single-page PDF for this page
      page_pdf = create_single_page_pdf(pdf_path, page_number)

      begin
        # Process the single page with AWS Textract
        result = @textract_service.extract_text_from_document(page_pdf)

        {
          text: result[:text],
          confidence: result[:confidence],
          blocks: result[:blocks] || [],
          method: result[:method]
        }

      ensure
        # Clean up the single page PDF
        page_pdf.close
        page_pdf.unlink
      end

    rescue => e
      Rails.logger.error("Failed to process page #{page_number}: #{e.message}")
      {
        text: "",
        confidence: 0.0,
        blocks: [],
        method: "failed"
      }
    end
  end

  def create_single_page_pdf(pdf_path, page_number)
    # Create a temporary file for the single page
    page_file = Tempfile.new([ "page", ".pdf" ])
    page_file.binmode

    begin
      # Use HexaPDF to extract a single page
      doc = HexaPDF::Document.open(pdf_path)

      if page_number > doc.pages.count
        raise StandardError, "Page #{page_number} does not exist (PDF has #{doc.pages.count} pages)"
      end

      # Create a new document with just this page
      new_doc = HexaPDF::Document.new
      page = doc.pages[page_number - 1] # HexaPDF uses 0-based indexing

      # Copy the page to the new document
      new_doc.pages << new_doc.import(page)

      # Write the single page PDF
      new_doc.write(page_file)
      page_file.rewind

      page_file

    rescue => e
      page_file.close
      page_file.unlink
      raise e
    end
  end
end
