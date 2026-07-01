# Service for processing documents via 3rd party API
# Sends document file and receives structured JSON data
# API Docs: http://35.226.97.168:8000/docs
class DocumentProcessorService
  # Transient errors (connection, timeout, 5xx) — safe to retry
  class ProcessingError < StandardError; end
  # Permanent errors (400, 422) — retrying won't help
  class PermanentError < StandardError; end

  API_BASE_URL = ENV.fetch("DOCUMENT_PROCESSOR_API_URL", "http://35.226.97.168:8000")
  TIMEOUT = ENV.fetch("DOCUMENT_PROCESSOR_TIMEOUT", 300).to_i # 5 minutes default

  def initialize
    validate_configuration!
  end

  # Process a document file and return structured data
  # @param file [Tempfile, File] The document file to process
  # @param metadata [Hash] Optional metadata (transaction_category, etc.)
  # @return [Hash] Structured transaction data
  def process(file, metadata = {})
    Rails.logger.info("[DocumentProcessorService] Processing document: #{file.path}")

    response = send_request(file, metadata)
    handle_response(response)
  rescue Faraday::TimeoutError
    raise ProcessingError, "Document processing timed out after #{TIMEOUT} seconds"
  rescue Faraday::ConnectionFailed => e
    raise ProcessingError, "Failed to connect to document processor API: #{e.message}"
  rescue Faraday::RetriableResponse => e
    status = e.response&.[](:status) || e.response&.status
    raise ProcessingError, "Document processor API error: status #{status}"
  rescue JSON::ParserError => e
    raise PermanentError, "Invalid JSON response from document processor API: #{e.message}"
  end

  # Check if the API is healthy
  # @return [Hash] Health status
  def health_check
    response = connection.get("/health")
    JSON.parse(response.body)
  rescue => e
    { "status" => "error", "message" => e.message }
  end

  private

  def validate_configuration!
    raise ProcessingError, "DOCUMENT_PROCESSOR_API_URL is not configured" if API_BASE_URL.blank?
  end

  def send_request(file, metadata)
    connection.post("/process") do |req|
      req.options.timeout = TIMEOUT
      req.body = build_multipart_body(file, metadata)
    end
  end

  def connection
    @connection ||= Faraday.new(url: API_BASE_URL) do |f|
      f.request :multipart
      f.request :url_encoded
      f.request :retry,
                max: 0,
                interval: 2,
                backoff_factor: 2,
                exceptions: [ Faraday::ConnectionFailed, Faraday::TimeoutError ],
                retry_statuses: [ 502, 503, 504 ],
                methods: [ :post ],
                retry_block: ->(env, _opts, retries, exc) {
                  Rails.logger.warn("[DocumentProcessorService] Retry #{retries}: #{exc&.message || "status #{env.status}"}")
                }
      f.headers["Accept"] = "application/json"
      f.options.timeout = TIMEOUT
      f.options.open_timeout = 15
      f.adapter Faraday.default_adapter
    end
  end

  # Third-party API expects multipart/form-data (see API schema):
  # - document: binary file (FilePart)
  # - transaction_category, listing_type, psa_type: optional strings
  # - use_gemini_vision, skip_cache: booleans (sent as "true"/"false")
  def build_multipart_body(file, metadata)
    body = {
      document: Faraday::Multipart::FilePart.new(
        file.path,
        detect_content_type(file),
        File.basename(file.path)
      )
    }

    body["transaction_category"] = metadata["transaction_category"].to_s if metadata["transaction_category"].present?
    body["listing_type"] = metadata["listing_type"].to_s if metadata["listing_type"].present?
    body["psa_type"] = metadata["psa_type"].to_s if metadata["psa_type"].present?
    body["use_gemini_vision"] = ActiveModel::Type::Boolean.new.cast(metadata.fetch("use_gemini_vision", true)).to_s
    body["skip_cache"] = ActiveModel::Type::Boolean.new.cast(metadata.fetch("skip_cache", false)).to_s

    body
  end

  def detect_content_type(file)
    if file.respond_to?(:content_type)
      file.content_type
    else
      # Detect by extension
      ext = File.extname(file.path).downcase
      case ext
      when ".pdf" then "application/pdf"
      when ".doc" then "application/msword"
      when ".docx" then "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
      else "application/octet-stream"
      end
    end
  end

  def handle_response(response)
    unless response.success?
      Rails.logger.error(
        "[DocumentProcessorService] API error status=#{response.status} body=#{response.body&.truncate(1000)}"
      )
    end

    case response.status
    when 200..299
      parse_success_response(response)
    when 400
      raise PermanentError, "Bad request: #{parse_error_message(response)}"
    when 401, 403
      raise PermanentError, "Authentication failed: #{parse_error_message(response)}"
    when 404
      raise PermanentError, "Document processor API endpoint not found"
    when 422
      raise PermanentError, "Unprocessable document: #{parse_error_message(response)}"
    when 429
      raise ProcessingError, "Rate limit exceeded. Please try again later."
    when 500..599
      raise ProcessingError, "Document processor API error: #{parse_error_message(response)}"
    else
      raise ProcessingError, "Unexpected response status: #{response.status}"
    end
  end

  def parse_success_response(response)
    result = JSON.parse(response.body)
    Rails.logger.info("[DocumentProcessorService] Successfully processed document")
    result
  end

  def parse_error_message(response)
    parsed = JSON.parse(response.body)
    parsed["error"] || parsed["message"] || "Unknown error"
  rescue JSON::ParserError
    response.body.to_s.truncate(200)
  end
end
