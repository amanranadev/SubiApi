require "ruby_llm"

module Ai
  class ContactCategorizationService
    def initialize
      @api_key = Rails.application.credentials.dig(:openai, :api_key) || ENV["OPENAI_API_KEY"]
      unless @api_key
        Rails.logger.error("OpenAI API key is not set. Contact categorization will be disabled.")
        raise StandardError, "OpenAI API key is not set."
      end

      @chat = RubyLLM.chat(
        model: "gpt-4o-mini",
        provider: :openai
      )

      @chat.with_instructions(contact_categorization_instructions)
    end

    def categorize_contact(contact_data, email_content = nil)
      begin
        contact_info = build_contact_info(contact_data, email_content)

        response = @chat.ask(contact_info)

        result = parse_categorization_response(response.content)

        Rails.logger.info("Successfully categorized contact: #{contact_data[:email]}")
        result
      rescue RubyLLM::Error => e
        Rails.logger.error("RubyLLM error categorizing contact: #{e.message}")
        # Return default categorization if AI fails
        default_categorization
      rescue StandardError => e
        Rails.logger.error("Unexpected error categorizing contact: #{e.message}")
        Rails.logger.error(e.backtrace.join("\n"))
        default_categorization
      end
    end

    def categorize_contacts_batch(contacts_data)
      begin
        batch_info = contacts_data.map { |contact| build_contact_info(contact) }

        response = @chat.ask(batch_categorization_prompt(batch_info))

        result = parse_batch_categorization_response(response.content)

        Rails.logger.info("Successfully categorized #{contacts_data.length} contacts")
        result
      rescue RubyLLM::Error => e
        Rails.logger.error("RubyLLM error categorizing contacts batch: #{e.message}")
        contacts_data.map { default_categorization }
      rescue StandardError => e
        Rails.logger.error("Unexpected error categorizing contacts batch: #{e.message}")
        Rails.logger.error(e.backtrace.join("\n"))
        contacts_data.map { default_categorization }
      end
    end

    private

    def build_contact_info(contact_data, email_content = nil)
      info = {
        name: contact_data[:individual_name] || contact_data[:name],
        company: contact_data[:company_name],
        email: contact_data[:email],
        phone: contact_data[:phone_number],
        website: contact_data[:website]
      }

      info[:email_content] = email_content if email_content.present?

      prompt = "Analyze this contact and categorize them as a real estate professional:\n\n"
      prompt += "Contact Information:\n"
      prompt += "- Name: #{info[:name]}\n" if info[:name].present?
      prompt += "- Company: #{info[:company]}\n" if info[:company].present?
      prompt += "- Email: #{info[:email]}\n" if info[:email].present?
      prompt += "- Phone: #{info[:phone]}\n" if info[:phone].present?
      prompt += "- Website: #{info[:website]}\n" if info[:website].present?

      if info[:email_content].present?
        prompt += "\nEmail Content (first 1000 characters):\n#{info[:email_content][0..1000]}\n"
      end

      prompt
    end

    def batch_categorization_prompt(contacts_info)
      prompt = "Analyze these contacts and categorize each as a real estate professional:\n\n"

      contacts_info.each_with_index do |contact_info, index|
        prompt += "Contact #{index + 1}:\n"
        prompt += "- Name: #{contact_info[:name]}\n" if contact_info[:name].present?
        prompt += "- Company: #{contact_info[:company]}\n" if contact_info[:company].present?
        prompt += "- Email: #{contact_info[:email]}\n" if contact_info[:email].present?
        prompt += "- Phone: #{contact_info[:phone]}\n" if contact_info[:phone].present?
        prompt += "- Website: #{contact_info[:website]}\n" if contact_info[:website].present?
        prompt += "\n"
      end

      prompt
    end

    def contact_categorization_instructions
      <<~INSTRUCTIONS
        You are an expert at categorizing real estate professionals based on their contact information and email content.

        Your task is to analyze contact information and determine if they are one of these real estate professional types:
        1. LENDER - Mortgage lenders, loan officers, mortgage brokers
        2. TITLE_COMPANY - Title companies, title agents, title insurance providers
        3. ESCROW_CLOSER - Escrow officers, closing attorneys, settlement agents
        4. INSPECTOR - Home inspectors, property inspectors, inspection companies
        5. OTHER - Any other real estate professional not in the above categories
        6. NOT_REAL_ESTATE - Not a real estate professional

        Consider these indicators:
        - Company names (e.g., "First National Bank", "ABC Title", "Smith Escrow", "Quality Inspections")
        - Email domains (e.g., "@bank.com", "@title.com", "@escrow.com", "@inspection.com")
        - Job titles in email signatures or content
        - Email content mentioning real estate transactions, loans, title work, inspections, etc.
        - Website content if available

        Return your analysis as a JSON object with this exact structure:
        {
          "category": "LENDER|TITLE_COMPANY|ESCROW_CLOSER|INSPECTOR|OTHER|NOT_REAL_ESTATE",
          "confidence": 0.0-1.0,
          "reasoning": "Brief explanation of why this categorization was chosen",
          "is_real_estate_professional": true/false
        }

        Be conservative - only categorize as a real estate professional if you have strong evidence.
        Confidence should reflect how certain you are about the categorization.
      INSTRUCTIONS
    end

    def parse_categorization_response(response_content)
      begin
        json_match = response_content.match(/\{.*\}/m)
        if json_match
          JSON.parse(json_match[0])
        else
          Rails.logger.warn("No JSON found in AI response: #{response_content}")
          default_categorization
        end
      rescue JSON::ParserError => e
        Rails.logger.error("Failed to parse AI response as JSON: #{e.message}")
        Rails.logger.error("Response content: #{response_content}")
        default_categorization
      end
    end

    def parse_batch_categorization_response(response_content)
      begin
        json_match = response_content.match(/\[.*\]/m)
        if json_match
          JSON.parse(json_match[0])
        else
          Rails.logger.warn("No JSON array found in AI response: #{response_content}")
          []
        end
      rescue JSON::ParserError => e
        Rails.logger.error("Failed to parse AI batch response as JSON: #{e.message}")
        Rails.logger.error("Response content: #{response_content}")
        []
      end
    end

    def default_categorization
      {
        "category" => "NOT_REAL_ESTATE",
        "confidence" => 0.0,
        "reasoning" => "Unable to determine category due to processing error",
        "is_real_estate_professional" => false
      }
    end
  end
end
