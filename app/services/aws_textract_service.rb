require "aws-sdk-textract"

class AwsTextractService
  def initialize
    aws_credentials = Rails.application.credentials.aws

    if aws_credentials.present? && aws_credentials[:access_key_id].present? && aws_credentials[:secret_access_key].present?
      @client = Aws::Textract::Client.new(
        region: aws_credentials[:region] || "us-east-1",
        access_key_id: aws_credentials[:access_key_id],
        secret_access_key: aws_credentials[:secret_access_key]
      )
    else
      raise StandardError, "AWS credentials not found in Rails credentials"
    end
  end

  def extract_text_from_document(file)
    begin
      file_content = read_file_content(file)

      # Check if file is too large for synchronous processing
      max_sync_size = 10 * 1024 * 1024 # 10MB
      if file_content.bytesize > max_sync_size
        Rails.logger.info("File size (#{file_content.bytesize} bytes) exceeds sync limit, using page-by-page processing")
        return extract_text_from_document_pages(file)
      end

      # Validate file content for sync processing
      validate_file_content(file_content)

      Rails.logger.info("Sending document to AWS Textract (sync) - Size: #{file_content.bytesize} bytes")

      response = @client.detect_document_text({
        document: {
          bytes: file_content
        }
      })

      extracted_text = extract_text_from_blocks(response.blocks)
      {
        text: extracted_text,
        confidence: calculate_average_confidence(response.blocks),
        method: "aws_textract",
        scanned: true
      }
    rescue Aws::Textract::Errors::ServiceError => e
      Rails.logger.error("AWS Textract service error: #{e.message}")
      Rails.logger.error("Error code: #{e.error_code}") if e.respond_to?(:error_code)
      Rails.logger.error("Request ID: #{e.request_id}") if e.respond_to?(:request_id)

      # Handle unsupported document format - might be corrupted or encrypted PDF
      if e.message.include?("unsupported document format")
        Rails.logger.warn("AWS Textract: Unsupported document format - PDF may be corrupted or encrypted")
        raise StandardError, "AWS Textract: Unsupported document format - PDF may be corrupted, encrypted, or in an unsupported format. Error: #{e.message}"
      end

      raise StandardError, "AWS Textract processing failed: #{e.message}"
    rescue => e
      Rails.logger.error("AWS Textract error: #{e.message}")
      raise StandardError, "Document processing failed: #{e.message}"
    end
  end

  def extract_text_from_document_pages(file)
    begin
      Rails.logger.info("Using page-by-page processing for large PDF")

      page_processor = PdfPageProcessor.new
      result = page_processor.extract_text_from_pdf_pages(file)

      Rails.logger.info("Page-by-page processing completed successfully")
      result
    rescue => e
      Rails.logger.error("Page-by-page processing failed: #{e.message}")
      raise StandardError, "Page-by-page processing failed: #{e.message}"
    end
  end



  def self.available?
    begin
      aws_credentials = Rails.application.credentials.aws
      aws_credentials.present? &&
      aws_credentials[:access_key_id].present? &&
      aws_credentials[:secret_access_key].present?
    rescue => e
      Rails.logger.error("Error checking AWS credentials availability: #{e.message}")
      false
    end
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

  def validate_file_content(content)
    # Check if content is empty
    if content.nil? || content.empty?
      raise StandardError, "File content is empty"
    end

    # Check file size limits (AWS Textract limit is 10MB for synchronous)
    max_size = 10 * 1024 * 1024 # 10MB
    if content.bytesize > max_size
      raise StandardError, "File size (#{content.bytesize} bytes) exceeds AWS Textract limit (#{max_size} bytes)"
    end

    # Check minimum size (very small files might be invalid)
    # Allow smaller files in test environment
    min_size = Rails.env.test? ? 10 : 100
    if content.bytesize < min_size
      raise StandardError, "File size (#{content.bytesize} bytes) is too small to be a valid document"
    end

    # Check if it looks like a valid PDF (basic header check)
    if content.start_with?("%PDF-")
      Rails.logger.info("Detected PDF file format")
    elsif content.start_with?("\x89PNG") || content.start_with?("\xFF\xD8\xFF")
      Rails.logger.info("Detected image file format")
    else
      Rails.logger.warn("Unknown file format - attempting to process anyway")
    end
  end

  def extract_text_from_blocks(blocks)
    return "" if blocks.nil? || blocks.empty?

    line_blocks = blocks.select { |block| block.block_type == "LINE" }
                       .sort_by { |block| [ block.geometry.bounding_box.top, block.geometry.bounding_box.left ] }

    text_lines = line_blocks.map(&:text).compact

    text_lines.join("\n")
  end

  def calculate_average_confidence(blocks)
    return 0.0 if blocks.nil? || blocks.empty?

    line_blocks = blocks.select { |block| block.block_type == "LINE" && block.confidence }

    return 0.0 if line_blocks.empty?

    total_confidence = line_blocks.sum(&:confidence)
    average_confidence = total_confidence / line_blocks.length

    average_confidence.round(2)
  end
end
