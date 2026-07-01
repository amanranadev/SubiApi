require "google/apis/people_v1"
require "google/apis/gmail_v1"
require "googleauth"

class ContactImportService
  attr_reader :user, :connected_account

  def initialize(user, connected_account)
    @user = user
    @connected_account = connected_account
  end

  # Import contacts from the connected account
  def import_contacts
    case @connected_account.provider
    when "google_oauth2"
      import_gmail_contacts
    when "microsoft_graph"
      import_outlook_contacts
    else
      { success: false, error: "Unsupported provider: #{@connected_account.provider}" }
    end
  end

  # Search contacts from the connected account
  def search_contacts(query)
    case @connected_account.provider
    when "google_oauth2"
      result = search_gmail_contacts(query)

      if result[:success] && result[:needs_gmail_scope]
        result[:warning] = "Gmail search requires additional permissions. Please reconnect your Google account to enable email-based contact search."
      end

      result
    when "microsoft_graph"
      search_outlook_contacts(query)
    else
      { success: false, error: "Unsupported provider: #{@connected_account.provider}" }
    end
  end

  private

  def import_gmail_contacts
    begin
      people_service = Google::Apis::PeopleV1::PeopleServiceService.new
      people_service.authorization = authorize_google

      # Get all contacts
      response = people_service.list_person_connections(
        "people/me",
        person_fields: "names,emailAddresses,phoneNumbers,organizations,urls",
        page_size: 1000
      )

      contacts = []
      response.connections&.each do |person|
        contact_data = parse_gmail_contact(person)
        next unless contact_data[:individual_name].present? || contact_data[:company_name].present? || contact_data[:email].present?

        # Check if contact already exists
        existing_contact = @user.contacts.find_by(
          external_id: person.resource_name,
          external_provider: "gmail"
        )

        unless existing_contact
          contact = @user.contacts.build(contact_data)
          if contact.save
            contacts << contact
          end
        end
      end

      { success: true, contacts: contacts, count: contacts.count }
    rescue Google::Apis::AuthorizationError, Signet::AuthorizationError => e
      Rails.logger.error "Gmail authorization error: #{e.message}"
      { success: false, error: "Authorization failed. Please reconnect your Gmail account." }
    rescue Google::Apis::ClientError, Google::Apis::ServerError => e
      Rails.logger.error "Gmail API error: #{e.message}"
      if e.message.include?("insufficient authentication scopes")
        { success: false, error: "Gmail account needs to be reconnected with contact permissions. Please disconnect and reconnect your Gmail account." }
      else
        { success: false, error: "Failed to import contacts from Gmail: #{e.message}" }
      end
    end
  end

  def search_gmail_contacts(query)
    begin
      people_service = Google::Apis::PeopleV1::PeopleServiceService.new
      gmail_service = Google::Apis::GmailV1::GmailService.new
      people_service.authorization = authorize_google
      gmail_service.authorization = authorize_google

      contacts = []
      seen_emails = Set.new

      # First, search saved contacts
      saved_contacts = search_saved_contacts(people_service, query)
      saved_contacts.each do |contact|
        contacts << contact
        seen_emails.add(contact[:email]) if contact[:email].present?
      end

      # Then, search email correspondents
      email_contacts, needs_gmail_scope = search_email_correspondents(gmail_service, query, seen_emails)
      contacts.concat(email_contacts)

      { success: true, contacts: contacts, count: contacts.count, needs_gmail_scope: needs_gmail_scope }
    rescue Google::Apis::AuthorizationError, Signet::AuthorizationError => e
      Rails.logger.error "Gmail authorization error: #{e.message}"
      { success: false, error: "Authorization failed. Please reconnect your Gmail account." }
    rescue Google::Apis::ClientError, Google::Apis::ServerError => e
      Rails.logger.error "Gmail API error: #{e.message}"
      if e.message.include?("insufficient authentication scopes")
        { success: false, error: "Gmail account needs to be reconnected with contact permissions. Please disconnect and reconnect your Gmail account." }
      else
        { success: false, error: "Failed to search contacts from Gmail: #{e.message}" }
      end
    end
  end

  def search_saved_contacts(people_service, query)
    contacts = []

    response = people_service.list_person_connections(
      "people/me",
      person_fields: "names,emailAddresses,phoneNumbers,organizations,urls",
      page_size: 1000
    )

    response.connections&.each do |person|
      contact_data = parse_gmail_contact(person)
      next unless contact_data[:individual_name].present? || contact_data[:company_name].present?

      # Filter by query (case-insensitive search)
      individual_name = contact_data[:individual_name]&.downcase || ""
      company_name = contact_data[:company_name]&.downcase || ""
      email = contact_data[:email]&.downcase || ""
      search_query = query.downcase

      next unless individual_name.include?(search_query) ||
                 company_name.include?(search_query) ||
                 email.include?(search_query)

      # Check if contact already exists
      existing_contact = @user.contacts.find_by(
        external_id: person.resource_name,
        external_provider: "gmail"
      )

      contacts << {
        external_id: person.resource_name,
        external_provider: "gmail",
        individual_name: contact_data[:individual_name],
        company_name: contact_data[:company_name],
        email: contact_data[:email],
        phone_number: contact_data[:phone_number],
        website: contact_data[:website],
        is_imported: existing_contact.present?,
        source: "saved_contact"
      }
    end

    contacts
  end

  def search_email_correspondents(gmail_service, query, seen_emails)
    contacts = []
    needs_gmail_scope = false

    # Search for emails where the query appears in from/to/cc/bcc fields
    # This searches email addresses and names without reading email content
    search_query = "from:#{query} OR to:#{query} OR cc:#{query} OR bcc:#{query}"

    begin
      # Search for messages - only get message IDs and basic metadata
      response = gmail_service.list_user_messages(
        "me",
        q: search_query,
        max_results: 10
      )

      response.messages&.each do |message|
        # Get only the message headers, not the full message content
        message_detail = gmail_service.get_user_message(
          "me",
          message.id,
          format: "metadata",
          metadata_headers: [ "From", "To", "Cc", "Bcc" ]
        )

        # Extract email addresses from headers only
        email_addresses = extract_email_addresses_from_headers(message_detail)

        email_addresses.each do |email_data|
          email = email_data[:email]
          next if email.blank? || seen_emails.include?(email)

          # Limit to 10 total email correspondent results
          break if contacts.length >= 10

          seen_emails.add(email)

          # Check if contact already exists
          existing_contact = @user.contacts.find_by(
            email: email,
            external_provider: "gmail"
          )

          contacts << {
            external_id: "email_#{email}",
            external_provider: "gmail",
            individual_name: email_data[:name] || email.split("@").first,
            company_name: extract_company_from_email(email),
            email: email,
            phone_number: nil,
            website: nil,
            is_imported: existing_contact.present?,
            source: "email_correspondent"
          }
        end
      end
    rescue Google::Apis::AuthorizationError => e
      Rails.logger.error "Gmail authorization error (missing scope): #{e.message}"
      needs_gmail_scope = true
      # Don't raise the error, just log it and return empty contacts
      # This allows the saved contacts search to still work
    rescue => e
      Rails.logger.error "Error searching email correspondents: #{e.message}"
    end

    [ contacts, needs_gmail_scope ]
  end

  def extract_email_addresses_from_headers(message)
    email_addresses = []

    # Extract from From header
    from_header = message.payload&.headers&.find { |h| h.name.downcase == "from" }
    if from_header&.value
      email_data = parse_email_header(from_header.value)
      email_addresses << email_data if email_data[:email].present?
    end

    # Extract from To header
    to_header = message.payload&.headers&.find { |h| h.name.downcase == "to" }
    if to_header&.value
      to_emails = to_header.value.split(",").map(&:strip)
      to_emails.each do |email_str|
        email_data = parse_email_header(email_str)
        email_addresses << email_data if email_data[:email].present?
      end
    end

    # Extract from Cc header
    cc_header = message.payload&.headers&.find { |h| h.name.downcase == "cc" }
    if cc_header&.value
      cc_emails = cc_header.value.split(",").map(&:strip)
      cc_emails.each do |email_str|
        email_data = parse_email_header(email_str)
        email_addresses << email_data if email_data[:email].present?
      end
    end

    # Extract from Bcc header (if available)
    bcc_header = message.payload&.headers&.find { |h| h.name.downcase == "bcc" }
    if bcc_header&.value
      bcc_emails = bcc_header.value.split(",").map(&:strip)
      bcc_emails.each do |email_str|
        email_data = parse_email_header(email_str)
        email_addresses << email_data if email_data[:email].present?
      end
    end

    email_addresses.uniq { |e| e[:email] }
  end

  def parse_email_header(email_string)
    # Handle formats like "John Doe <john@example.com>" or just "john@example.com"
    if email_string.include?("<") && email_string.include?(">")
      # Extract name and email from "Name <email@domain.com>" format
      name_match = email_string.match(/^(.+?)\s*<(.+?)>$/)
      if name_match
        return {
          name: name_match[1].strip,
          email: name_match[2].strip
        }
      end
    else
      # Just email address
      email_match = email_string.match(/^([^\s]+@[^\s]+)$/)
      if email_match
        return {
          name: nil,
          email: email_match[1].strip
        }
      end
    end

    { name: nil, email: nil }
  end

  def extract_company_from_email(email)
    domain = email.split("@").last
    domain.split(".").first.capitalize if domain.present?
  end

  def import_outlook_contacts
    begin
      # Get access token from connected account
      access_token = @connected_account.auth_data&.dig("token")
      return { success: false, error: "No access token available" } unless access_token

      # Microsoft Graph API endpoint for contacts
      url = "https://graph.microsoft.com/v1.0/me/contacts"

      response = HTTParty.get(url,
        headers: { "Authorization" => "Bearer #{access_token}" },
        query: { "$top" => 1000 }
      )

      if response.success?
        data = JSON.parse(response.body)
        contacts = []

        data["value"]&.each do |contact_data|
          parsed_contact = parse_outlook_contact(contact_data)
          next unless parsed_contact[:individual_name].present? || parsed_contact[:company_name].present?

          # Check if contact already exists
          existing_contact = @user.contacts.find_by(
            external_id: contact_data["id"],
            external_provider: "outlook"
          )

          unless existing_contact
            contact = @user.contacts.build(parsed_contact)
            if contact.save
              contacts << contact
            end
          end
        end

        { success: true, contacts: contacts, count: contacts.count }
      else
        { success: false, error: "Failed to fetch contacts from Outlook: #{response.code}" }
      end
    rescue => e
      Rails.logger.error "Outlook API error: #{e.message}"
      { success: false, error: "Failed to import contacts from Outlook: #{e.message}" }
    end
  end

  def search_outlook_contacts(query)
    begin
      # Get access token from connected account
      access_token = @connected_account.auth_data&.dig("token")
      return { success: false, error: "No access token available" } unless access_token

      # Microsoft Graph API endpoint for searching contacts
      url = "https://graph.microsoft.com/v1.0/me/contacts"

      response = HTTParty.get(url,
        headers: { "Authorization" => "Bearer #{access_token}" },
        query: {
          "$top" => 50,
          "$filter" => "startswith(displayName,'#{query}') or startswith(givenName,'#{query}') or startswith(surname,'#{query}') or startswith(companyName,'#{query}')"
        }
      )

      if response.success?
        data = JSON.parse(response.body)
        contacts = []

        data["value"]&.each do |contact_data|
          parsed_contact = parse_outlook_contact(contact_data)
          next unless parsed_contact[:individual_name].present? || parsed_contact[:company_name].present?

          # Check if contact already exists
          existing_contact = @user.contacts.find_by(
            external_id: contact_data["id"],
            external_provider: "outlook"
          )

          contacts << {
            external_id: contact_data["id"],
            external_provider: "outlook",
            individual_name: parsed_contact[:individual_name],
            company_name: parsed_contact[:company_name],
            email: parsed_contact[:email],
            phone_number: parsed_contact[:phone_number],
            website: parsed_contact[:website],
            is_imported: existing_contact.present?
          }
        end

        { success: true, contacts: contacts, count: contacts.count }
      else
        { success: false, error: "Failed to search contacts from Outlook: #{response.code}" }
      end
    rescue => e
      Rails.logger.error "Outlook API error: #{e.message}"
      { success: false, error: "Failed to search contacts from Outlook: #{e.message}" }
    end
  end

  def parse_gmail_contact(person)
    name = person.names&.first
    email = person.email_addresses&.first&.value
    phone = person.phone_numbers&.first&.value
    organization = person.organizations&.first
    url = person.urls&.first&.value

    individual_name = if name && (name.given_name.present? || name.family_name.present?)
      "#{name.given_name} #{name.family_name}".strip
    elsif email.present?
      email.split("@").first.capitalize
    else
      nil
    end

    {
      individual_name: individual_name,
      company_name: organization&.name,
      email: email,
      phone_number: phone,
      website: url,
      external_id: person.resource_name,
      external_provider: "gmail",
      vendor_type: "Imported Contact"
    }
  end

  def parse_outlook_contact(contact_data)
    {
      individual_name: [ contact_data["givenName"], contact_data["surname"] ].compact.join(" ").presence,
      company_name: contact_data["companyName"],
      email: contact_data["emailAddresses"]&.first&.dig("address"),
      phone_number: contact_data["mobilePhone"] || contact_data["businessPhones"]&.first,
      website: contact_data["webSite"],
      external_id: contact_data["id"],
      external_provider: "outlook",
      vendor_type: "Imported Contact"
    }
  end

  def authorize_google
    credentials = Google::Auth::UserRefreshCredentials.new(
      client_id: ENV["GOOGLE_CLIENT_ID"],
      client_secret: ENV["GOOGLE_CLIENT_SECRET"],
      refresh_token: @connected_account.auth_data&.dig("refresh_token"),
      scope: [
        "https://www.googleapis.com/auth/calendar",
        "https://www.googleapis.com/auth/calendar.events",
        "https://www.googleapis.com/auth/userinfo.profile",
        "https://www.googleapis.com/auth/userinfo.email",
        "https://www.googleapis.com/auth/contacts.readonly",
        "https://www.googleapis.com/auth/gmail.readonly"
      ]
    )

    credentials.refresh! if credentials.expired?
    credentials
  end
end
