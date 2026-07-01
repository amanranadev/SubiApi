class ClientExtractionService
  attr_reader :transaction, :user, :team

  def initialize(transaction)
    @transaction = transaction
    @user = transaction.user
    @team = transaction.team || user.teams.first
  end

  def extract_clients
    return [] unless transaction.buyers_and_sellers.present?

    buyers_and_sellers_data = parse_buyers_and_sellers
    return [] unless buyers_and_sellers_data

    extracted_clients = []

    # Extract buyers (only if representing them)
    if buyers_and_sellers_data["buyers"].present?
      buyers_and_sellers_data["buyers"].each do |buyer_data|
        next unless buyer_data["representing"] == true
        client = extract_client_from_data(buyer_data, "buyer")
        extracted_clients << client if client
      end
    end

    # Extract sellers (only if representing them)
    if buyers_and_sellers_data["sellers"].present?
      buyers_and_sellers_data["sellers"].each do |seller_data|
        next unless seller_data["representing"] == true
        client = extract_client_from_data(seller_data, "seller")
        extracted_clients << client if client
      end
    end

    extracted_clients.compact
  end

  private

  def parse_buyers_and_sellers
    data = transaction.buyers_and_sellers

    # Handle case where buyers_and_sellers is already a hash
    return data if data.is_a?(Hash)

    # Handle case where buyers_and_sellers is a JSON string
    if data.is_a?(String)
      begin
        parsed = JSON.parse(data)
        # Handle double-encoded JSON
        parsed = JSON.parse(parsed) if parsed.is_a?(String)
        return parsed
      rescue JSON::ParserError => e
        Rails.logger.error "Failed to parse buyers_and_sellers JSON: #{e.message}"
        return nil
      end
    end

    nil
  end

  def extract_client_from_data(person_data, client_type)
    # Validate required data
    return nil unless person_data.is_a?(Hash)
    return nil unless person_data["firstName"].present? || person_data["lastName"].present?
    return nil unless person_data["email"].present? || person_data["phone"].present?

    # Build full name
    name_parts = [ person_data["firstName"], person_data["lastName"] ].compact
    return nil if name_parts.empty?

    full_name = name_parts.join(" ").strip
    email = person_data["email"]&.strip&.downcase
    phone = normalize_phone(person_data["phone"])

    # Try to find existing client
    existing_client = find_existing_client(full_name, email, phone)

    if existing_client
      Rails.logger.info "Found existing client #{existing_client.id} for #{client_type}: #{full_name}"
      return existing_client
    end

    # Create new client if we have enough information
    if email.present? && full_name.present?
      client_data = build_client_data(person_data, full_name, email, phone, client_type)

      begin
        # Use a savepoint so that a DB constraint failure does not abort the outer transaction.
        client = ActiveRecord::Base.transaction(requires_new: true) do
          Client.create!(client_data)
        end
        Rails.logger.info "Created new client #{client.id} for #{client_type}: #{full_name}"
        return client
      rescue ActiveRecord::RecordNotUnique => e
        # Another record with this email already exists globally. Try to find it and return it.
        Rails.logger.warn "Client with email #{email} already exists (global unique violation). Searching globally."
        return Client.find_by(email: email)
      rescue ActiveRecord::RecordInvalid => e
        Rails.logger.error "Failed to create client for #{client_type} #{full_name}: #{e.message}"
        Rails.logger.error "Client data: #{client_data.inspect}"
        return nil
      end
    end

    Rails.logger.debug "Insufficient data to create client for #{client_type}: #{person_data}"
    nil
  end

  def find_existing_client(full_name, email, phone)
    # Build search conditions
    conditions = []
    params = {}

    # Search by email if present
    if email.present?
      conditions << "LOWER(email) = :email"
      params[:email] = email
    end

    # Search by phone if present and email not found
    if phone.present?
      phone_condition = "phone = :phone OR phone = :formatted_phone"
      params[:phone] = phone
      params[:formatted_phone] = format_phone_display(phone)

      if conditions.any?
        conditions << "(#{phone_condition})"
      else
        conditions << phone_condition
      end
    end

    # Search by name as fallback if we have email or phone
    if full_name.present? && (email.present? || phone.present?)
      name_condition = "LOWER(name) = :name"
      params[:name] = full_name.downcase

      if conditions.any?
        conditions << "(#{name_condition})"
      else
        conditions << name_condition
      end
    end

    return nil if conditions.empty?

    # Search within user's clients first, then team's clients, then globally by email.
    # The global fallback is important: the clients table has a unique index on email,
    # so we must find an existing record before attempting to create a new one.
    query = user.clients.where(conditions.join(" OR "), params)
    client = query.first

    if client.nil? && team.present?
      client = Client.where(team: team).where(conditions.join(" OR "), params).first
    end

    if client.nil? && email.present?
      client = Client.find_by(email: email)
    end

    client
  end

  def build_client_data(person_data, full_name, email, phone, client_type)
    {
      name: full_name,
      email: email,
      phone: phone || "N/A",
      address: transaction.address || "N/A",
      city: extract_city_from_address(transaction.address) || "N/A",
      state: extract_state_from_address(transaction.address) || "N/A",
      zip_code: extract_zip_from_address(transaction.address) || "N/A",
      user: user,
      team: team
    }
  end

  def normalize_phone(phone)
    return nil if phone.blank?

    # Remove all non-digit characters
    digits = phone.gsub(/\D/, "")

    # Return nil if we don't have enough digits
    return nil if digits.length < 10

    # Handle US phone numbers (10 or 11 digits)
    if digits.length == 11 && digits.start_with?("1")
      digits = digits[1..-1]
    end

    return nil if digits.length != 10

    digits
  end

  def format_phone_display(phone_digits)
    return phone_digits unless phone_digits.length == 10

    "(#{phone_digits[0..2]}) #{phone_digits[3..5]}-#{phone_digits[6..9]}"
  end

  def extract_city_from_address(address)
    return nil if address.blank?

    # Simple extraction: assume format like "123 Main St, City, State 12345"
    parts = address.split(",").map(&:strip)
    return parts[1] if parts.length >= 3

    nil
  end

  def extract_state_from_address(address)
    return nil if address.blank?

    # Look for state in last part before ZIP
    parts = address.split(",").map(&:strip)
    return nil if parts.length < 2

    last_part = parts.last
    # Extract state from "State 12345" format
    if last_part.match(/^([A-Z]{2})\s+\d{5}/)
      return $1
    end

    # If second to last part looks like a state
    if parts.length >= 3
      state_part = parts[-2]
      return state_part if state_part.match(/^[A-Z]{2}$/)
    end

    nil
  end

  def extract_zip_from_address(address)
    return nil if address.blank?

    # Look for 5-digit ZIP code
    zip_match = address.match(/\b(\d{5})\b/)
    return zip_match[1] if zip_match

    nil
  end
end
