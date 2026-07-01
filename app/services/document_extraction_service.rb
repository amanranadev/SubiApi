require "pdf-reader"
require "docx"
require "hexapdf"
require "logger"
require_relative "aws_textract_service"
require_relative "pdf_page_processor"

class DocumentExtractionService
  def self.logger
    if defined?(Rails) && Rails.logger
      Rails.logger
    else
      @logger ||= Logger.new(STDOUT)
    end
  end

  def logger
    self.class.logger
  end
  def initialize
    # Check if we have AWS credentials for Textract
    @aws_available = aws_credentials_available?
  rescue => e
    logger.warn("Error initializing DocumentExtractionService: #{e.message}")
    @aws_available = false
  end

  def extract_text(file)
    # Main extraction method - routes to appropriate extractor based on file type
    # NOTE: OCR is only used as a fallback for PDFs (when standard extraction fails)
    #       or as the primary method for images (which have no text layer)
    content_type =
      if file.respond_to?(:content_type) && file.content_type
        file.content_type
      else
        "application/pdf"
      end

    case content_type
    when "application/pdf"
      # For PDFs: Try standard extraction first, OCR only if it fails
      extract_from_pdf(file)
    when "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
      extract_from_docx(file)
    when "application/msword"
      extract_from_doc(file)
    when "text/plain"
      extract_from_text(file)
    when /^image\//
      extract_from_image(file)
    else
      # Try to extract as PDF as fallback
      begin
        extract_from_pdf(file)
      rescue => e
        raise StandardError, "Unsupported file type and PDF extraction failed: #{e.message}"
      end
    end
  end


  def flatten_pdf(input_path)
    begin
      # Try Ghostscript first (most reliable for flattening)
      flattened_path = flatten_pdf_with_ghostscript(input_path)

      # If Ghostscript fails, try alternative methods
      if !flattened_path || !File.exist?(flattened_path) || File.size(flattened_path) == 0
        logger.warn("Ghostscript flattening failed, trying alternative methods")

        # Try using system print-to-PDF if available
        flattened_path = flatten_pdf_with_system_print(input_path)

        # If all methods fail, return original path
        if !flattened_path || !File.exist?(flattened_path) || File.size(flattened_path) == 0
          logger.warn("All flattening methods failed, using original PDF")
          return input_path
        end
      end

      flattened_path

    rescue => e
      logger.warn("PDF flattening failed: #{e.message}")
      # Return original path if flattening fails
      input_path
    end
  end

  def flatten_pdf_with_ghostscript(input_path)
    # Check if Ghostscript is available
    unless system("which gs > /dev/null 2>&1")
      logger.warn("Ghostscript (gs) not found in PATH. Please install Ghostscript for PDF flattening.")
      return nil
    end

    # Validate and sanitize file paths
    return nil unless valid_file_path?(input_path)

    logger.info("Input PDF file size: #{File.size(input_path)} bytes")

    # Create a temporary file for the flattened PDF
    flattened_file = Tempfile.new([ "flattened_pdf", ".pdf" ])
    output_path = flattened_file.path
    flattened_file.close

    begin
      # Use Ghostscript to flatten the PDF and burn in form field values
      # This actually converts form fields to visible text in the PDF
      # Use array format to avoid command injection
      gs_command = [
        "gs",
        "-o", output_path,
        "-sDEVICE=pdfwrite",
        "-dNOPAUSE",
        "-dBATCH",
        "-dSAFER",
        "-dFlattenAnnotations=true",
        "-dFlattenFonts=true",
        "-dCompressPages=true",
        input_path
      ]

      logger.info("Running Ghostscript command: #{gs_command.join(' ')}")
      result = system(*gs_command)

      if result && File.exist?(output_path) && File.size(output_path) > 0
        logger.info("Successfully flattened PDF with Ghostscript: #{input_path} -> #{output_path}")
        logger.info("Flattened file size: #{File.size(output_path)} bytes")
        output_path
      else
        logger.warn("Ghostscript flattening failed - command returned: #{result}")
        logger.warn("Output file exists: #{File.exist?(output_path)}")
        logger.warn("Output file size: #{File.size(output_path) if File.exist?(output_path)}")
        File.unlink(output_path) if File.exist?(output_path)
        nil
      end
    rescue => e
      logger.warn("Ghostscript flattening error: #{e.message}")
      File.unlink(output_path) if File.exist?(output_path)
      nil
    end
  end

  def flatten_pdf_with_system_print(input_path)
    # This is a fallback when Ghostscript is not available

    # Try using lpr (Linux/Unix print system)
    if system("which lpr > /dev/null 2>&1")
      logger.info("Attempting to use lpr for PDF flattening")
      # This is a basic attempt - may not work in all environments
      return nil
    end

    # Try using cupsfilter if available
    if system("which cupsfilter > /dev/null 2>&1")
      logger.info("Attempting to use cupsfilter for PDF flattening")

      # Validate file paths
      return nil unless valid_file_path?(input_path)

      # Create a temporary file for the output
      output_file = Tempfile.new([ "cupsfilter_output", ".pdf" ])
      output_path = output_file.path
      output_file.close

      begin
        # Use array format to avoid command injection
        cups_command = [ "cupsfilter", "-p", input_path ]
        result = system(*cups_command, out: output_path)

        if result && File.exist?(output_path) && File.size(output_path) > 0
          logger.info("Successfully flattened PDF with cupsfilter")
          return output_path
        else
          File.unlink(output_path) if File.exist?(output_path)
          return nil
        end
      rescue => e
        logger.warn("System print flattening error: #{e.message}")
        File.unlink(output_path) if File.exist?(output_path)
        return nil
      end
    end

    logger.warn("No system print methods available for PDF flattening")
    nil
  end

  private

  def extract_from_pdf(file)
    begin
      file.rewind if file.respond_to?(:rewind)

      # materialize to a temp path (works for all upload types)
      content = if file.respond_to?(:read)
                  c = file.read; file.rewind; c
      elsif file.respond_to?(:path) && File.exist?(file.path)
                  File.binread(file.path)
      else
                  raise "Cannot read PDF file"
      end

      Tempfile.create([ "pdf_extraction", ".pdf" ]) do |tmp|
        tmp.binmode
        tmp.write(content)
        tmp.flush

        # Flatten PDF first to make form field values readable as text
        logger.info("Flattening PDF: #{tmp.path}")
        flattened_path = flatten_pdf(tmp.path)
        logger.info("Flattened PDF path: #{flattened_path}")

        # Extract text using advanced methods that can access form field data
        logger.info("Extracting text using advanced PDF tools")
        result_text = extract_text_with_advanced_tools(flattened_path)
        logger.info("Extracted text length: #{result_text.length} characters")
        logger.info("First 200 characters: #{result_text[0..200]}") if result_text.length > 0

        # If no text extracted from flattened PDF, try original PDF with advanced tools
        if result_text.strip.empty?
          logger.info("No text from flattened PDF, trying original PDF with advanced tools")
          result_text = extract_text_with_advanced_tools(tmp.path)
          logger.info("Extracted text length from original: #{result_text.length} characters")
          logger.info("First 200 characters from original: #{result_text[0..200]}") if result_text.length > 0
        end

        # Filter Authentisign noise if present (Solution 2 from diagnosis)
        result_text = filter_authentisign_noise(result_text)

        # Validate extraction quality (Solution 1 from diagnosis)
        quality_check = validate_extraction_quality(result_text)
        if quality_check[:quality] == :poor
          logger.warn("Poor extraction quality detected: #{quality_check[:reason]}")
          logger.warn("  Details: #{quality_check.except(:quality, :reason).inspect}")
        end

        # Debug: Try to get page count and basic PDF info
        begin
          reader = PDF::Reader.new(tmp.path)
          logger.info("PDF has #{reader.page_count} pages")
          reader.pages.each_with_index do |page, index|
            page_text = page.text
            logger.info("Page #{index + 1} text length: #{page_text.length} characters")
            if page_text.length > 0
              logger.info("Page #{index + 1} first 100 chars: #{page_text[0..100]}")
            end
          end
        rescue => e
          logger.warn("Error analyzing PDF pages: #{e.message}")
        end

        # Clean up flattened file
        File.unlink(flattened_path) if File.exist?(flattened_path)

        # OCR FALLBACK: Use OCR if standard extraction failed OR yielded poor quality (Solution 3 from diagnosis)
        # OCR is expensive and slow, so we only use it when absolutely necessary
        should_use_ocr = result_text.strip.empty? || quality_check[:quality] == :poor

        if should_use_ocr
          reason = result_text.strip.empty? ? "no text extracted" : quality_check[:reason]
          logger.info("Standard extraction #{reason}, attempting OCR fallback (AWS Textract)")
          if aws_credentials_available?
            logger.info("Using AWS Textract for OCR extraction")
            begin
              # Try OCR with the original file first (not flattened)
              # Some PDFs may be corrupted after flattening but work with original
              ocr_result = extract_with_textract(file)
              result_text = ocr_result[:text]
              confidence = ocr_result[:confidence]
              method = ocr_result[:method]
              scanned = ocr_result[:scanned]
              logger.info("OCR extraction successful: #{result_text.length} characters")

              # Re-validate OCR result quality
              ocr_quality = validate_extraction_quality(result_text)
              if ocr_quality[:quality] == :poor
                logger.warn("OCR extraction also yielded poor quality: #{ocr_quality[:reason]}")
              end
            rescue => e
              # If OCR fails with "unsupported document format", try alternative approaches
              if e.message.include?("unsupported document format")
                logger.warn("AWS Textract: Unsupported document format, attempting alternative extraction")

                # Try page-by-page OCR as fallback (sometimes works when full-document OCR fails)
                # This uses PdfPageProcessor which extracts pages individually
                page_ocr_success = false
                begin
                  logger.info("Attempting page-by-page OCR (sometimes works when full-document OCR fails)")
                  page_processor = PdfPageProcessor.new
                  page_result = page_processor.extract_text_from_pdf_pages(file)

                  if page_result && page_result[:text] && page_result[:text].strip.length > 100
                    logger.info("Page-by-page OCR successful: #{page_result[:text].length} characters")
                    filtered_page_text = filter_authentisign_noise(page_result[:text])
                    page_quality = validate_extraction_quality(filtered_page_text)

                    if page_quality[:quality] == :good || filtered_page_text.strip.length > 1000
                      logger.info("Page-by-page OCR yielded usable text")
                      result_text = page_result[:text]
                      confidence = page_result[:confidence] || 0.7
                      method = page_result[:method] || "aws_textract_page_by_page"
                      scanned = page_result[:scanned] || true
                      page_ocr_success = true
                    else
                      logger.warn("Page-by-page OCR yielded poor quality: #{page_quality[:reason]}")
                    end
                  else
                    logger.warn("Page-by-page OCR failed or yielded insufficient text")
                  end
                rescue => page_error
                  logger.warn("Page-by-page OCR failed: #{page_error.message}")
                end

                # If page-by-page OCR didn't work, try extracting from original (non-flattened) PDF with advanced tools
                # Sometimes the flattened PDF is corrupted but original works
                unless page_ocr_success
                  begin
                    logger.info("Attempting extraction from original PDF (bypassing flattening)")
                    original_text = extract_text_with_advanced_tools(tmp.path)

                  if original_text && original_text.strip.length > 100
                    logger.info("Successfully extracted #{original_text.length} characters from original PDF")
                    result_text = filter_authentisign_noise(original_text)
                    quality_check = validate_extraction_quality(result_text)

                    # CRITICAL: Only accept if quality is actually good
                    # Don't accept just because text length > 500 - that could be all metadata/UUIDs
                    if quality_check[:quality] == :good
                      logger.info("Original PDF extraction yielded good quality text, using it")
                      method = "advanced-pdf-tools (original, no flattening)"
                      scanned = false
                      confidence = 0.7  # Lower confidence since OCR failed
                    else
                      logger.warn("Original PDF extraction yielded poor quality: #{quality_check[:reason]}")
                      logger.warn("  Details: #{quality_check.except(:quality, :reason).inspect}")

                      # Last resort: If we have SOME text (even if poor quality) and OCR is not supported,
                      # accept it with very low confidence rather than completely failing
                      # This allows the evidence engine to at least try to extract what it can
                      # Use original_text (before filtering) to check length, as filtering may remove content
                      original_length = original_text ? original_text.strip.length : 0
                      if original_length > 50
                        logger.warn("Accepting poor quality extraction as last resort (OCR not supported for this PDF format)")
                        logger.warn("  Original text length: #{original_length} chars")
                        logger.warn("  Quality issue: #{quality_check[:reason]}")
                        logger.warn("  This PDF may be image-based or have layers that prevent proper text extraction")
                        # Use original_text (unfiltered) since filtered version may be too short
                        result_text = original_text
                        method = "advanced-pdf-tools (original, poor quality - OCR not supported)"
                        scanned = true  # Mark as scanned since we suspect it's image-based
                        confidence = 0.3  # Very low confidence
                      else
                        raise StandardError, "Original PDF extraction also yielded poor quality: #{quality_check[:reason]}. This PDF likely needs OCR but OCR is not supported for this format. Original text length: #{original_length} chars."
                      end
                    end
                  else
                    raise StandardError, "Original PDF extraction yielded insufficient text (#{original_text&.length || 0} chars)"
                  end
                rescue => fallback_error
                  logger.error("All extraction methods failed:")
                  logger.error("  Standard extraction: #{reason}")
                  logger.error("  OCR (Textract): #{e.message}")
                  logger.error("  Original PDF fallback: #{fallback_error.message}")
                  logger.error("This PDF may be corrupted, encrypted, or in an unsupported format")
                  raise StandardError, "PDF extraction failed: All methods (standard, OCR, fallback) failed. PDF may be corrupted, encrypted, or unsupported. Last error: #{fallback_error.message}"
                end
                end  # End of unless page_ocr_success
              else
                logger.warn("OCR extraction failed: #{e.message}")
                raise StandardError, "OCR extraction failed: #{e.message}"
              end
            end
          else
            if quality_check[:quality] == :poor
              logger.error("Extraction quality is poor but OCR not available")
              logger.error("  Reason: #{quality_check[:reason]}")
              logger.error("  This PDF may not be processable without OCR")
              raise StandardError, "PDF extraction failed and AWS Textract not available"
            else
              logger.warn("No OCR service available (AWS Textract not configured)")
              raise StandardError, "PDF extraction failed and AWS Textract not available"
            end
          end
        end

        return {
          text: result_text,
          scanned: scanned || result_text.strip.empty?,
          method: method || "advanced-pdf-tools + flattened",
          confidence: confidence
        }
      end
    rescue => e
      logger.warn("PDF extraction failed: #{e.message}")

      # Check if error is due to unsupported document format
      if e.message.include?("unsupported document format")
        logger.error("PDF appears to be corrupted, encrypted, or in unsupported format")
        raise StandardError, "PDF extraction failed: Document format is unsupported. The PDF may be corrupted, encrypted, or in a format that cannot be processed. Original error: #{e.message}"
      end

      if aws_credentials_available?
        raise StandardError, "PDF extraction failed and OCR fallback also failed: #{e.message}"
      else
        raise StandardError, "PDF extraction failed and AWS Textract not available"
      end
    end
  end

  def extract_from_docx(file)
    begin
      file.rewind if file.respond_to?(:rewind)

      # Handle different file types
      if file.respond_to?(:path) && File.exist?(file.path)
        doc = Docx::Document.open(file.path)
      elsif file.respond_to?(:read)
        # For Rack::Test::UploadedFile, create a temporary file
        content = file.read
        file.rewind
        temp_file = Tempfile.new([ "docx_extraction", ".docx" ])
        temp_file.binmode
        temp_file.write(content)
        temp_file.rewind

        begin
          doc = Docx::Document.open(temp_file.path)
        ensure
          temp_file.close
          temp_file.unlink
        end
      else
        raise StandardError, "Cannot read DOCX file"
      end

      text = doc.paragraphs.map(&:text).join("\n")

      if text.strip.present?
        { text: text, scanned: false, method: "docx" }
      else
        raise StandardError, "No text extracted from DOCX"
      end
    rescue => e
      logger.error("DOCX extraction failed: #{e.message}")
      raise StandardError, "DOCX extraction failed: #{e.message}"
    end
  end

  def extract_from_doc(file)
    # For .doc files, we'll need to use a different approach
    # For now, we'll try to convert to text or use Textract
    if @aws_available
      extract_with_textract(file)
    else
      raise StandardError, "DOC extraction not supported without AWS Textract"
    end
  end

  def extract_from_text(file)
    begin
      file.rewind if file.respond_to?(:rewind)
      text = file.read

      if text.strip.present?
        { text: text, scanned: false, method: "text" }
      else
        raise StandardError, "No text content found"
      end
    rescue => e
      logger.error("Text extraction failed: #{e.message}")
      raise StandardError, "Text extraction failed: #{e.message}"
    end
  end

  def extract_from_image(file)
    # Images require OCR since they have no text layer
    # This is the only case where OCR is the primary (and only) method
    if @aws_available
      logger.info("Extracting text from image using AWS Textract (images require OCR)")
      extract_with_textract(file)
    else
      logger.warn("Image OCR not available (AWS Textract not configured)")
      raise StandardError, "Image OCR not available without AWS Textract"
    end
  end

  def extract_with_textract(file)
    # This method is only called as a fallback for PDFs or for image files
    # It should NOT be called for regular PDFs with text layers
    logger.info("Using AWS Textract for OCR extraction (fallback/required for images)")

    begin
      # Ensure file is in a proper state for AWS Textract
      prepared_file = prepare_file_for_textract(file)

      textract_service = AwsTextractService.new
      result = textract_service.extract_text_from_document(prepared_file)

      logger.info("AWS Textract extraction completed successfully")
      logger.info("Extracted text length: #{result[:text].length} characters")
      logger.info("Confidence: #{result[:confidence]}%")

      result
    rescue StandardError => e
      logger.error("AWS Textract extraction failed: #{e.message}")
      raise StandardError, "OCR extraction failed: #{e.message}"
    end
  end

  def prepare_file_for_textract(file)
    # Create a temporary file with proper binary encoding for AWS Textract
    temp_file = Tempfile.new([ "textract_input", ".pdf" ])
    temp_file.binmode

    begin
      # Read the original file content
      if file.respond_to?(:read)
        file.rewind if file.respond_to?(:rewind)
        content = file.read
      elsif file.respond_to?(:path) && File.exist?(file.path)
        content = File.read(file.path)
      else
        raise StandardError, "Cannot read file for AWS Textract processing"
      end

      # Ensure binary encoding
      content.force_encoding("BINARY") if content.respond_to?(:force_encoding)

      # Write to temporary file
      temp_file.write(content)
      temp_file.rewind

      # Add methods to make it compatible with our service
      temp_file.define_singleton_method(:content_type) { "application/pdf" }
      temp_file.define_singleton_method(:original_filename) { "document.pdf" }

      temp_file
    rescue => e
      temp_file.close
      temp_file.unlink
      raise e
    end
  end

  def extract_text_with_advanced_tools(pdf_path)
    # Try multiple advanced extraction methods that can access form field data
    methods = [
      [ "pdftotext", -> { extract_with_pdftotext(pdf_path) } ],
      [ "mutool", -> { extract_with_mutool(pdf_path) } ],
      [ "pdf-reader", -> { extract_with_pdf_reader(pdf_path) } ]
    ]

    methods.each do |method_name, method_proc|
      begin
        text = method_proc.call
        if text && text.strip.length > 0
          logger.info("Successfully extracted text using #{method_name}")
          return text
        end
      rescue => e
        logger.warn("Extraction method #{method_name} failed: #{e.message}")
      end
    end

    logger.warn("All advanced extraction methods failed")
    ""
  end

  def extract_with_pdftotext(pdf_path)
    # Use pdftotext with layout preservation to extract form field data
    return nil unless system("which pdftotext > /dev/null 2>&1")
    return nil unless valid_file_path?(pdf_path)

    logger.info("Extracting text with pdftotext -layout")
    # Use Open3 to safely execute command and avoid command injection
    require "open3"
    stdout, stderr, status = Open3.capture3("pdftotext", "-layout", pdf_path, "-")

    if status.success?
      stdout.strip
    else
      logger.warn("pdftotext failed: #{stderr}")
      nil
    end
  end

  def extract_with_mutool(pdf_path)
    # Use mutool to extract text from content streams and XObjects
    return nil unless system("which mutool > /dev/null 2>&1")
    return nil unless valid_file_path?(pdf_path)

    logger.info("Extracting text with mutool draw -F text")
    # Use Open3 to safely execute command and avoid command injection
    require "open3"
    stdout, stderr, status = Open3.capture3("mutool", "draw", "-F", "text", pdf_path)

    if status.success?
      stdout.strip
    else
      logger.warn("mutool failed: #{stderr}")
      nil
    end
  end

  def extract_with_pdf_reader(pdf_path)
    # Fallback to pdf-reader for basic text extraction
    logger.info("Extracting text with pdf-reader")
    PDF::Reader.new(pdf_path).pages.map(&:text).join("\n")
  end

  def aws_credentials_available?
    begin
      AwsTextractService.available?
    rescue => e
      logger.warn("AWS Textract service not available: #{e.message}")
      false
    end
  end

  def filter_authentisign_noise(text)
    return text if text.nil? || text.empty?

    # Count Authentisign occurrences
    authentisign_count = text.scan(/Authentisign\s+ID:/i).length

    # If more than 10 occurrences, filter them out
    if authentisign_count > 10
      logger.info("Filtering #{authentisign_count} Authentisign ID occurrences")
      # Remove Authentisign ID lines and convert form feeds to newlines
      filtered = text.gsub(/Authentisign\s+ID:.*?\n/i, "")
                     .gsub(/\f/, "\n")  # Convert form feeds to newlines
                     .strip

      logger.info("Filtered text length: #{filtered.length} (was #{text.length})")
      return filtered
    end

    text
  end

  def validate_extraction_quality(text)
    return { quality: :poor, reason: "empty" } if text.strip.empty?

    # Check for excessive Authentisign noise
    authentisign_count = text.scan(/Authentisign\s+ID:/i).length
    total_lines = text.lines.count
    authentisign_ratio = authentisign_count.to_f / [ total_lines, 1 ].max

    if authentisign_ratio > 0.5  # More than 50% Authentisign IDs
      return {
        quality: :poor,
        reason: "excessive_authentisign_metadata",
        authentisign_count: authentisign_count,
        total_lines: total_lines
      }
    end

    # Remove metadata patterns before checking content quality
    # This includes Authentisign IDs, UUIDs, and other metadata
    cleaned_text = text
      .gsub(/Authentisign\s+ID:.*?\n/i, "")  # Remove Authentisign IDs
      .gsub(/[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}/i, "")  # Remove UUIDs
      .gsub(/\s+/, " ")  # Normalize whitespace
      .strip

    # Check for minimal actual content (less than 1000 chars of non-metadata)
    if cleaned_text.length < 1000
      return {
        quality: :poor,
        reason: "insufficient_content",
        cleaned_length: cleaned_text.length,
        original_length: text.length
      }
    end

    # Check for key PSA phrases (should be present in valid PSA)
    # This is the most important check - even if text length is OK, missing PSA content means poor quality
    psa_phrases = [
      /Purchase\s+Price/i,
      /Earnest\s+Money/i,
      /Form\s+21/i,
      /Closing\s+Date/i,
      /RESIDENTIAL\s+PURCHASE/i,
      /PURCHASE\s+AND\s+SALE/i
    ]

    has_psa_content = psa_phrases.any? { |pattern| cleaned_text.match?(pattern) }
    unless has_psa_content
      return {
        quality: :poor,
        reason: "missing_psa_content",
        cleaned_length: cleaned_text.length,
        original_length: text.length,
        sample_text: cleaned_text[0..200]  # Include sample for debugging
      }
    end

    # Check for excessive UUID/metadata repetition (indicates mostly metadata, not content)
    uuid_pattern = /[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}/i
    uuid_count = text.scan(uuid_pattern).length
    if uuid_count > 10 && uuid_count.to_f / [ total_lines, 1 ].max > 0.3  # More than 30% of lines are UUIDs
      return {
        quality: :poor,
        reason: "excessive_uuid_metadata",
        uuid_count: uuid_count,
        total_lines: total_lines,
        cleaned_length: cleaned_text.length
      }
    end

    { quality: :good }
  end

  def valid_file_path?(path)
    return false if path.nil? || path.empty?

    # Check for dangerous characters that could be used for command injection
    dangerous_chars = %w[; & | ` $ ( ) { } [ ] \\ " ' < >]
    return false if dangerous_chars.any? { |char| path.include?(char) }

    # Ensure path is absolute and within expected directories
    return false unless File.absolute_path?(path)

    # Check if file exists and is readable
    return false unless File.exist?(path) && File.readable?(path)

    # Additional security: ensure path doesn't contain directory traversal
    normalized_path = File.expand_path(path)
    return false if normalized_path.include?("..")

    true
  rescue => e
    logger.warn("File path validation failed: #{e.message}")
    false
  end
end
