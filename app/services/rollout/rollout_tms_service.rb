# frozen_string_literal: true

require "httparty"
require "jwt"
require "digest"

module Rollout
  # Service for syncing transactions to external TMS via Rollout's Universal TMS API
  #
  # Rollout provides a unified API to interact with multiple TMS providers
  # (Dotloop, SkySlope, etc.) using a single interface.
  #
  # API Documentation: https://guides.rollout.com/tms-reference
  class RolloutTmsService
    BASE_URL = "https://tms.universal.rollout.com/api"

    def initialize(rollout_credential)
      @credential = rollout_credential
      @client_id = Rails.application.credentials.dig(:rollout, :client_id)
      @client_secret = Rails.application.credentials.dig(:rollout, :client_secret)

      raise ArgumentError, "Rollout client_id not configured" unless @client_id
      raise ArgumentError, "Rollout client_secret not configured" unless @client_secret
      raise ArgumentError, "Invalid rollout credential" unless @credential&.credential_id
    end

    # Create a new transaction in the TMS
    # Returns the external TMS ID on success
    def create_transaction(transaction)
      response = make_request(:post, "/transactions", wrap_payload(transaction))

      if response.success?
        parsed = JSON.parse(response.body, symbolize_names: true)
        Rails.logger.info "[RolloutTmsService] Response: #{response.body}"
        parsed[:id]
      else
        handle_error(response, "create")
      end
    end

    # Create a document in the TMS (linked to a transaction when available)
    # Returns external document ID on success
    def create_document(user_upload, external_transaction_id: nil)
      payload = build_document_payload(user_upload, external_transaction_id)
      response = make_request(:post, "/documents", payload)

      if response.success?
        parsed = JSON.parse(response.body, symbolize_names: true)
        Rails.logger.info "[RolloutTmsService] Document create response: #{response.body}"
        parsed[:id]
      else
        handle_error(response, "create document")
      end
    end

    # Update an existing transaction in the TMS
    # Uses PUT as per Rollout API spec
    def update_transaction(external_id, transaction)
      response = make_request(:put, "/transactions/#{external_id}", wrap_payload(transaction))

      unless response.success?
        handle_error(response, "update")
      end
    end

    # Delete a transaction from the TMS
    def delete_transaction(external_id)
      response = make_request(:delete, "/transactions/#{external_id}")

      unless response.success?
        handle_error(response, "delete")
      end
    end

    # Fetch available offices from the TMS
    # Returns array of office objects with id and name
    def fetch_offices
      response = make_request(:get, "/offices")

      if response.success?
        parsed = JSON.parse(response.body, symbolize_names: true)
        # Handle different response formats from various TMS providers
        parsed[:offices] || parsed[:data] || parsed || []
      else
        handle_error(response, "fetch offices")
      end
    end

    # Fetch available task templates (compliance checklists) from the TMS
    # Returns array of template objects with id and name
    def fetch_task_templates
      response = make_request(:get, "/taskTemplates")

      if response.success?
        parsed = JSON.parse(response.body, symbolize_names: true)
        # Handle different response formats from various TMS providers
        parsed[:taskTemplates] || parsed[:data] || parsed || []
      else
        handle_error(response, "fetch task templates")
      end
    end

    # Fetch available lead sources from the TMS
    # Returns array of source objects with id and name
    def fetch_sources
      response = make_request(:get, "/sources")

      if response.success?
        parsed = JSON.parse(response.body, symbolize_names: true)
        # Handle different response formats from various TMS providers
        parsed[:sources] || parsed[:data] || parsed || []
      else
        handle_error(response, "fetch sources")
      end
    end

    # Fetch available users from the TMS
    # Supports optional email search for large user lists (e.g., SkySlope with 60k+ users)
    # Returns array of user objects with id, firstName, lastName, email
    def fetch_users(email: nil, limit: 50)
      path = "/users?limit=#{limit}"
      path += "&email=#{CGI.escape(email)}" if email.present?

      response = make_request(:get, path)

      if response.success?
        parsed = JSON.parse(response.body, symbolize_names: true)
        # Handle different response formats from various TMS providers
        parsed[:users] || parsed[:data] || parsed || []
      else
        handle_error(response, "fetch users")
      end
    end

    private

    def headers(include_content_type: true)
      h = {
        "Authorization" => "Bearer #{generate_jwt_token}",
        "x-rollout-credential-id" => @credential.credential_id
      }
      h["Content-Type"] = "application/json" if include_content_type
      h
    end

    # Generate a signed JWT token for Rollout API authentication
    # Token format matches what's used in rollout_controller.rb for frontend
    def generate_jwt_token
      now = Time.current.to_i
      payload = {
        iss: @client_id,
        sub: @credential.user_id.to_s,
        iat: now,
        exp: now + 900 # 15 minutes
      }

      JWT.encode(payload, @client_secret, "HS512")
    end

    def make_request(method, path, body = nil)
      url = "#{BASE_URL}#{path}"
      # Don't include Content-Type for bodyless requests (like DELETE)
      request_headers = headers(include_content_type: body.present?)
      options = { headers: request_headers, timeout: 30 }

      Rails.logger.info "[RolloutTmsService] Request: #{method.upcase} #{url}"
      Rails.logger.info "[RolloutTmsService] Headers: #{request_headers.except('Authorization').inspect}"

      if body
        json_body = body.to_json
        Rails.logger.info "[RolloutTmsService] Body: #{json_body}"
        options[:body] = json_body
      end

      response = HTTParty.send(method, url, options)
      Rails.logger.info "[RolloutTmsService] Response: #{response.code} - #{response.body.to_s[0..200]}"
      response
    end

    def handle_error(response, operation)
      error_message = begin
        JSON.parse(response.body)["error"] || response.body
      rescue
        response.body
      end

      Rails.logger.error "[RolloutTmsService] Failed to #{operation} transaction: #{response.code} - #{error_message}"
      raise "TMS sync failed: #{error_message}"
    end

    # Build payload for Rollout API (no wrapper needed per docs)
    def wrap_payload(transaction)
      payload = build_payload(transaction)
      Rails.logger.info "[RolloutTmsService] Payload: #{payload.to_json}"
      payload
    end

    # Build payload matching Rollout's Universal TMS API format
    # See: https://guides.rollout.com/tms-reference
    def build_payload(transaction)
      transaction_type = map_transaction_category(transaction.transaction_category)

      payload = {
        # Required fields
        transactionName: transaction.description.presence || transaction.address || "Untitled Transaction",
        transactionType: transaction_type,
        property: build_property(transaction),
        # Dates (formatted as ISO strings)
        closingDate: format_date(transaction.close_date),
        acceptanceDate: format_date(transaction.pend_date),
        listingDate: format_date(transaction.date),
        # Transaction details
        titleCompany: transaction.title_co.presence || "",
        mortgageCompany: transaction.lender.presence || "",
        status: map_status(transaction.status),
        stage: map_stage(transaction.status),
        sideRepresented: map_side_represented(transaction),
        # Commission info
        buySideCommissionAmount: to_decimal(transaction.buyer_comm),
        sellSideCommissionAmount: to_decimal(transaction.listing_comm),
        totalCommissionRate: to_decimal(transaction.list_sale_percent),
        totalCommissionAmount: calculate_total_commission(transaction),
        # Metadata
        description: "Synced from SUBI",
        source: "subi"
      }

      # Add SkySlope-specific required fields
      if @credential.app_key == RolloutCredential::SKYSLOPE
        office_id = @credential.metadata&.dig("office_id")
        checklist_id = @credential.metadata&.dig("compliance_checklist_id")
        user_id = @credential.metadata&.dig("participating_user_id")
        source_id = @credential.metadata&.dig("source_id")

        if office_id.blank?
          raise ArgumentError, "SkySlope requires an officeId. Please configure your office in settings."
        end
        if checklist_id.blank?
          raise ArgumentError, "SkySlope requires a compliance checklist. Please configure your checklist in settings."
        end
        if user_id.blank?
          raise ArgumentError, "SkySlope requires a participating user. Please configure your user in settings."
        end
        if source_id.blank?
          raise ArgumentError, "SkySlope requires a lead source. Please configure your lead source in settings."
        end

        payload[:officeId] = office_id
        payload[:complianceChecklistId] = checklist_id
        payload[:participatingUserIds] = [ user_id ]
        payload[:sourceId] = source_id
      end

      # Remove nil values but keep empty strings (API requires some fields)
      payload.compact
    end

    def build_document_payload(user_upload, external_transaction_id)
      raise ArgumentError, "Invalid upload: file is not attached" unless user_upload&.file&.attached?

      blob = user_upload.file.blob
      file_url = user_upload.file_signed_url(expires_in: 24.hours)
      raise ArgumentError, "Unable to build file URL for upload #{user_upload.id}" if file_url.blank?

      {
        name: blob.filename.to_s,
        category: "transaction_document",
        status: "active",
        type: "file",
        fileUrl: file_url,
        fileSize: blob.byte_size,
        mimeType: blob.content_type.to_s,
        fileSignature: blob.checksum.presence || Digest::MD5.hexdigest("#{blob.filename}-#{blob.byte_size}-#{blob.created_at.to_i}"),
        folderId: external_transaction_id.presence || user_upload.related_transaction_id.to_s,
        created: user_upload.created_at&.iso8601,
        updated: user_upload.updated_at&.iso8601,
        receivedDate: user_upload.created_at&.to_date&.iso8601,
        requiresSignature: false,
        isSigned: false,
        signedBy: nil,
        signedDate: nil,
        isActive: true,
        transactionId: external_transaction_id.presence || user_upload.related_transaction_id.to_s,
        userId: user_upload.user_id.to_s
      }.compact
    end

    def build_property(transaction)
      {
        mlsNumber: transaction.nwmls_number.presence || "N/A",
        price: to_decimal(transaction.amount) || to_decimal(transaction.listing_price),
        address: build_address(transaction)
      }
    end

    # Build address matching Rollout schema exactly
    # Required: type, street, city, state, code, country
    # Optional: county
    def build_address(transaction)
      parsed = parse_address(transaction)
      {
        type: map_property_type(transaction),
        street: parsed[:street],
        city: parsed[:city],
        state: parsed[:state],
        code: parsed[:zip],
        country: "US",
        county: ""
      }
    end

    # Parse address from transaction - handles both separate city_state and combined address
    def parse_address(transaction)
      address = transaction.address || ""
      city_state = transaction.city_state || ""

      # If city_state is populated, use it
      if city_state.present?
        return {
          street: extract_street(address),
          city: extract_city(city_state) || "Unknown",
          state: extract_state(city_state) || "Unknown",
          zip: extract_zip(city_state) || "00000"
        }
      end

      # Otherwise try to parse from the full address
      # Format: "123 Main St, City, ST 12345" or "123 Main St, City, State 12345"
      parts = address.split(",").map(&:strip)
      if parts.length >= 2
        street = parts[0]
        # Last part typically has "State ZIP" or "ST ZIP"
        last_part = parts.last
        zip_match = last_part.match(/(\d{5}(?:-\d{4})?)/)
        zip = zip_match&.[](1) || "00000"
        state_match = last_part.match(/\b([A-Z]{2})\b/)
        state = state_match&.[](1) || "Unknown"
        city = parts.length >= 3 ? parts[-2] : (parts[1].gsub(/\s*[A-Z]{2}\s*\d{5}.*/, "").strip.presence || "Unknown")
        {
          street: street,
          city: city,
          state: state,
          zip: zip
        }
      else
        {
          street: address.presence || "Unknown",
          city: "Unknown",
          state: "Unknown",
          zip: "00000"
        }
      end
    end

    def extract_street(address)
      return "Unknown" if address.blank?
      # Take everything before the first comma
      address.split(",").first&.strip || address
    end

    def extract_zip(city_state)
      return nil if city_state.blank?
      match = city_state.match(/\b(\d{5}(?:-\d{4})?)\b/)
      match&.[](1)
    end

    def map_transaction_category(category)
      case category
      when "LISTING" then "listing"
      when "PSA" then "purchase"
      else category&.downcase || "purchase"
      end
    end

    # Map transaction status to TMS status
    # Valid Dotloop statuses for PURCHASE_OFFER: PRE_OFFER, UNDER_CONTRACT, WITHDRAWN, SOLD, TERMINATED
    def map_status(status)
      case status&.upcase
      when "COMPLETED", "CLOSED" then "SOLD"
      when "CANCELLED", "CANCELED" then "TERMINATED"
      when "PENDING" then "UNDER_CONTRACT"
      when "IN_PROGRESS", "ACTIVE" then "PRE_OFFER"
      when "ARCHIVE" then "WITHDRAWN"
      else "PRE_OFFER"
      end
    end

    # Map transaction status to TMS stage
    # Stage uses same values as status for Dotloop
    def map_stage(status)
      map_status(status)
    end

    def map_side_represented(transaction)
      # representing can be an array like ["buyer"] or a string
      representing = transaction.representing
      value = representing.is_a?(Array) ? representing.first : representing

      if value.present?
        case value.to_s.upcase
        when "BUYER" then "buyer"
        when "SELLER" then "seller"
        when "BOTH" then "both"
        else "buyer"
        end
      else
        # Default based on transaction type
        transaction.transaction_category == "LISTING" ? "seller" : "buyer"
      end
    end

    def map_property_type(transaction)
      case transaction.psa_type
      when "RESIDENTIAL" then "residential"
      when "CONDOMINIUM" then "condo"
      when "COMMERCIAL" then "commercial"
      when "VACANT_LAND" then "land"
      when "MULTIFAMILY" then "multi_family"
      when "MANUFACTURED_HOME_LEASED_LAND" then "manufactured"
      else "residential"
      end
    end

    def format_date(date)
      return nil if date.blank?
      date.strftime("%Y-%m-%d")
    end

    def to_decimal(value)
      return nil if value.blank?
      value.to_f
    end

    def calculate_total_commission(transaction)
      buyer = to_decimal(transaction.buyer_comm)
      seller = to_decimal(transaction.listing_comm)
      return nil if buyer.nil? && seller.nil?
      (buyer || 0) + (seller || 0)
    end

    # Extract city from combined "City, State" field
    def extract_city(city_state)
      return nil if city_state.blank?
      city_state.split(",").first&.strip
    end

    # Extract state from combined "City, State" field
    def extract_state(city_state)
      return nil if city_state.blank?
      city_state.split(",").last&.strip
    end
  end
end
