class AiContactMatchingJob < ActiveJob::Base
  queue_as :default

  def perform(user_id, connected_account_id)
    user = User.find_by(id: user_id)
    return unless user

    connected_account = user.connected_accounts.find_by(id: connected_account_id)
    return unless connected_account&.provider == "google_oauth2"

    # Broadcast job started
    JobNotificationService.broadcast_job_started(
      self.class.name,
      job_id,
      user_id,
      { connected_account_id: connected_account_id }
    )

    Rails.logger.info "Starting AI contact matching for user #{user_id}"

    begin
      # Initialize services
      contact_service = ContactImportService.new(user, connected_account)
      ai_service = Ai::ContactCategorizationService.new

      JobNotificationService.broadcast_streaming_update(
        self.class.name,
        job_id,
        user_id,
        {
          stage: "gathering_contacts",
          message: "Gathering contacts from Google...",
          progress: 10
        }
      )

      all_contacts = gather_all_contacts(contact_service)

      JobNotificationService.broadcast_streaming_update(
        self.class.name,
        job_id,
        user_id,
        {
          stage: "contacts_gathered",
          message: "Found #{all_contacts.length} contacts. Fetching email content...",
          progress: 30,
          contacts_count: all_contacts.length
        }
      )

      # Get email content for contacts that have email addresses
      contacts_with_emails = all_contacts.select { |c| c[:email].present? }
      email_contents = fetch_email_contents(connected_account, contacts_with_emails)

      # Broadcast progress: Email content fetched
      JobNotificationService.broadcast_streaming_update(
        self.class.name,
        job_id,
        user_id,
        {
          stage: "email_content_fetched",
          message: "Fetched email content for #{contacts_with_emails.length} contacts. Starting AI categorization...",
          progress: 50,
          emails_processed: contacts_with_emails.length
        }
      )

      # Categorize contacts using AI with streaming updates
      categorized_contacts = categorize_contacts_with_streaming(ai_service, all_contacts, email_contents, user_id)

      # Broadcast progress: AI categorization complete
      JobNotificationService.broadcast_streaming_update(
        self.class.name,
        job_id,
        user_id,
        {
          stage: "ai_categorization_complete",
          message: "AI categorization complete. Finding best matches...",
          progress: 80,
          categories_found: categorized_contacts.keys.select { |k| categorized_contacts[k].any? }
        }
      )

      # Find best matches for each category
      best_matches = find_best_matches(categorized_contacts)

      # Broadcast progress: Best matches found
      JobNotificationService.broadcast_streaming_update(
        self.class.name,
        job_id,
        user_id,
        {
          stage: "best_matches_found",
          message: "Found #{best_matches.values.compact.length} best matches. Saving results...",
          progress: 90,
          matches_found: best_matches.values.compact.length
        }
      )

      # Save the results
      save_contact_matches(user, best_matches)

      # Broadcast job completed
      JobNotificationService.broadcast_job_completed(
        self.class.name,
        job_id,
        user_id,
        {
          connected_account_id: connected_account_id,
          total_contacts_processed: all_contacts.length,
          matches_found: best_matches.values.compact.length,
          categories_found: best_matches.keys
        }
      )

      Rails.logger.info "Completed AI contact matching for user #{user_id}. Found #{best_matches.values.compact.length} matches across #{best_matches.keys.length} categories."

    rescue => e
      Rails.logger.error "Error in AiContactMatchingJob: #{e.message}"
      Rails.logger.error e.backtrace.join("\n")

      # Broadcast job failed
      JobNotificationService.broadcast_job_failed(
        self.class.name,
        job_id,
        user_id,
        {
          connected_account_id: connected_account_id,
          error: e.message
        }
      )
      raise e
    end
  end

  private

  def gather_all_contacts(contact_service)
    contacts = []

    # Get saved contacts
    people_service = Google::Apis::PeopleV1::PeopleServiceService.new
    people_service.authorization = contact_service.send(:authorize_google)

    response = people_service.list_person_connections(
      "people/me",
      person_fields: "names,emailAddresses,phoneNumbers,organizations,urls",
      page_size: 1000
    )

    response.connections&.each do |person|
      contact_data = contact_service.send(:parse_gmail_contact, person)
      next unless contact_data[:individual_name].present? || contact_data[:company_name].present? || contact_data[:email].present?

      contacts << {
        external_id: person.resource_name,
        external_provider: "gmail",
        individual_name: contact_data[:individual_name],
        company_name: contact_data[:company_name],
        email: contact_data[:email],
        phone_number: contact_data[:phone_number],
        website: contact_data[:website],
        source: "saved_contact"
      }
    end

    # Get email correspondents
    gmail_service = Google::Apis::GmailV1::GmailService.new
    gmail_service.authorization = contact_service.send(:authorize_google)

    # Search for real estate related emails
    real_estate_queries = [
      "mortgage OR loan OR lender",
      "title OR closing OR escrow",
      "inspection OR inspector",
      "real estate OR property OR home"
    ]

    seen_emails = Set.new
    real_estate_queries.each do |query|
      begin
        response = gmail_service.list_user_messages(
          "me",
          q: query,
          max_results: 20
        )

        response.messages&.each do |message|
          message_detail = gmail_service.get_user_message(
            "me",
            message.id,
            format: "metadata",
            metadata_headers: [ "From", "To", "Cc", "Bcc" ]
          )

          email_addresses = contact_service.send(:extract_email_addresses_from_headers, message_detail)

          email_addresses.each do |email_data|
            email = email_data[:email]
            next if email.blank? || seen_emails.include?(email)

            seen_emails.add(email)

            contacts << {
              external_id: "email_#{email}",
              external_provider: "gmail",
              individual_name: email_data[:name] || email.split("@").first,
              company_name: contact_service.send(:extract_company_from_email, email),
              email: email,
              phone_number: nil,
              website: nil,
              source: "email_correspondent"
            }
          end
        end
      rescue => e
        Rails.logger.warn "Error searching for emails with query '#{query}': #{e.message}"
      end
    end

    contacts.uniq { |c| c[:email] }
  end

  def fetch_email_contents(connected_account, contacts)
    email_contents = {}

    return email_contents unless contacts.any?

    gmail_service = Google::Apis::GmailV1::GmailService.new
    gmail_service.authorization = ContactImportService.new(nil, connected_account).send(:authorize_google)

    # Limit to first 50 contacts to avoid rate limits
    contacts.first(50).each do |contact|
      next unless contact[:email].present?

      begin
        # Search for recent emails from this contact
        search_query = "from:#{contact[:email]} OR to:#{contact[:email]}"
        response = gmail_service.list_user_messages(
          "me",
          q: search_query,
          max_results: 3
        )

        if response.messages&.any?
          # Get the most recent email content
          message = gmail_service.get_user_message(
            "me",
            response.messages.first.id,
            format: "full"
          )

          # Extract text content from the email
          content = extract_email_text_content(message)
          email_contents[contact[:email]] = content if content.present?
        end
      rescue => e
        Rails.logger.warn "Error fetching email content for #{contact[:email]}: #{e.message}"
      end
    end

    email_contents
  end

  def extract_email_text_content(message)
    return nil unless message.payload

    # Try to get text content from the message payload
    if message.payload.body&.data
      # Simple text content - try to decode base64
      begin
        decoded_content = Base64.urlsafe_decode64(message.payload.body.data)
        return decoded_content
      rescue => e
        # If base64 decode fails, try using the data as-is
        return message.payload.body.data
      end
    end

    # Look for text parts in multipart messages
    if message.payload.parts
      message.payload.parts.each do |part|
        if part.mime_type == "text/plain" && part.body&.data
          begin
            decoded_content = Base64.urlsafe_decode64(part.body.data)
            return decoded_content
          rescue => e
            return part.body.data
          end
        end
      end
    end

    nil
  rescue => e
    Rails.logger.warn "Error extracting email text content: #{e.message}"
    nil
  end

  def categorize_contacts(ai_service, contacts, email_contents)
    categorized_contacts = {
      "LENDER" => [],
      "TITLE_COMPANY" => [],
      "ESCROW_CLOSER" => [],
      "INSPECTOR" => [],
      "OTHER" => []
    }

    # Process contacts in batches to avoid rate limits
    contacts.each_slice(10) do |contact_batch|
      contact_batch.each do |contact|
        email_content = email_contents[contact[:email]]
        categorization = ai_service.categorize_contact(contact, email_content)

        category = categorization["category"]
        if categorized_contacts.key?(category) && categorization["is_real_estate_professional"]
          categorized_contacts[category] << {
            contact: contact,
            categorization: categorization
          }
        end
      end

      # Small delay between batches to respect rate limits
      sleep(1)
    end

    categorized_contacts
  end

  def categorize_contacts_with_streaming(ai_service, contacts, email_contents, user_id)
    categorized_contacts = {
      "LENDER" => [],
      "TITLE_COMPANY" => [],
      "ESCROW_CLOSER" => [],
      "INSPECTOR" => [],
      "OTHER" => []
    }

    total_contacts = contacts.length
    processed_count = 0

    # Process contacts in batches to avoid rate limits
    contacts.each_slice(10) do |contact_batch|
      contact_batch.each do |contact|
        email_content = email_contents[contact[:email]]
        categorization = ai_service.categorize_contact(contact, email_content)

        category = categorization["category"]
        if categorized_contacts.key?(category) && categorization["is_real_estate_professional"]
          categorized_contacts[category] << {
            contact: contact,
            categorization: categorization
          }

          # Broadcast individual contact categorization result
          JobNotificationService.broadcast_streaming_update(
            self.class.name,
            job_id,
            user_id,
            {
              stage: "categorizing_contacts",
              message: "Categorized #{contact[:individual_name] || contact[:email]} as #{category}",
              progress: 50 + (processed_count.to_f / total_contacts * 30).to_i,
              contact_categorized: {
                name: contact[:individual_name] || contact[:email],
                category: category,
                confidence: categorization["confidence"],
                is_real_estate: categorization["is_real_estate_professional"]
              }
            }
          )
        end

        processed_count += 1
      end

      # Small delay between batches to respect rate limits
      sleep(1)
    end

    categorized_contacts
  end

  def find_best_matches(categorized_contacts)
    best_matches = {}

    categorized_contacts.each do |category, contacts|
      next if contacts.empty?

      # Sort by confidence and select the best match
      best_contact = contacts.max_by { |c| c[:categorization]["confidence"] }

      if best_contact && best_contact[:categorization]["confidence"] > 0.6
        best_matches[category.downcase] = {
          contact: best_contact[:contact],
          confidence: best_contact[:categorization]["confidence"],
          reasoning: best_contact[:categorization]["reasoning"]
        }
      end
    end

    best_matches
  end

  def save_contact_matches(user, best_matches)
    # Create or update user's contact matches
    best_matches.each do |category, match_data|
      contact_data = match_data[:contact]

      # Check if contact already exists
      existing_contact = user.contacts.find_by(
        email: contact_data[:email],
        external_provider: contact_data[:external_provider]
      )

      if existing_contact
        # Update existing contact with new category
        existing_contact.update!(
          vendor_type: category.humanize,
          ai_confidence: match_data[:confidence],
          ai_reasoning: match_data[:reasoning]
        )
      else
        # Create new contact
        user.contacts.create!(
          individual_name: contact_data[:individual_name],
          company_name: contact_data[:company_name],
          email: contact_data[:email],
          phone_number: contact_data[:phone_number],
          website: contact_data[:website],
          external_id: contact_data[:external_id],
          external_provider: contact_data[:external_provider],
          vendor_type: category.humanize,
          ai_confidence: match_data[:confidence],
          ai_reasoning: match_data[:reasoning]
        )
      end
    end
  end
end
