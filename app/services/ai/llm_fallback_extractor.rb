require "json"

module Ai
  # LLM Fallback Extractor - Tier 2
  # Only used when deterministic extraction fails or produces suspect captures
  # Strictly constrained to prevent hallucinations
  class LlmFallbackExtractor
    def initialize(ai_service)
      @ai_service = ai_service
    end

    def extract_with_llm_fallback(field_key, field_label, text_snippet, candidates: [], suspect_value: nil)
      return nil unless should_use_llm_fallback?(field_key, suspect_value)
      return nil if text_snippet.nil? || text_snippet.strip.empty?

      # Constrain to local snippet (max 2000 chars to avoid context overflow)
      snippet = text_snippet[0..2000]

      # Build structured prompt with candidates if available
      prompt = build_structured_prompt(field_key, field_label, snippet, candidates, suspect_value)

      begin
        response = @ai_service.client.chat(
          parameters: {
            model: "gpt-4o-mini",
            messages: [
              {
                role: "system",
                content: build_system_prompt
              },
              {
                role: "user",
                content: prompt
              }
            ],
            temperature: 0.1, # Low temperature for deterministic extraction
            max_tokens: 200
          }
        )

        result = parse_llm_response(response, snippet)
        return nil unless result

        # Validate: never allow inventing values absent from snippet
        if result[:value] && !value_exists_in_snippet?(result[:value], snippet)
          Rails.logger.warn("LlmFallbackExtractor: LLM returned value not found in snippet, rejecting: #{result[:value]}")
          return nil
        end

        result
      rescue => e
        Rails.logger.error("LlmFallbackExtractor: Error calling LLM: #{e.message}")
        nil
      end
    end

    private

    def should_use_llm_fallback?(field_key, suspect_value)
      # Use LLM when:
      # 1. Extractor returned null for critical fields (nil or null string)
      # 2. Suspect capture detected (e.g., county="State Zip")
      critical_fields = [ :purchase_price, :amount, :earnest_money_amount ]

      # For critical fields, allow LLM fallback if value is nil/null
      if critical_fields.include?(field_key)
        return true if suspect_value.nil? || suspect_value == nil || suspect_value.to_s == "null"
      end

      # For suspect captures (wrong values extracted)
      return true if suspect_value && is_suspect_capture?(field_key, suspect_value)

      false
    end

    def is_suspect_capture?(field_key, value)
      return false unless value.is_a?(String)

      # Known suspect patterns
      suspect_patterns = {
        county: [ "State Zip", "City", "Address", "State", "Zip" ],
        address: [ "Legal Description", "Tax Parcel", "Exhibit" ],
        title_company: [ "_____", ";", "✘", "☒" ],
        closing_agent: [ "_____", ";", "✘", "☒", "Promissory Note" ],
        escrow_agent: [ "_____", ";", "✘", "☒" ],
        city: [ "State Zip", "Address" ],
        state: [ "Zip", "Address" ]
      }

      suspects = suspect_patterns[field_key] || []
      suspects.any? { |pattern| value.include?(pattern) }
    end

    def build_system_prompt
      <<~PROMPT
        You are a document extraction assistant. Your job is to extract specific field values from contract text snippets.

        CRITICAL RULES:
        1. You MUST only return values that exist in the provided text snippet
        2. You MUST NOT invent, infer, or guess values
        3. You MUST return null if the value is not clearly present in the snippet
        4. You MUST identify the exact text span where the value appears
        5. You MUST explain why you chose this value (or why you returned null)

        Return your response as JSON with this structure:
        {
          "value": "extracted value or null",
          "span": "exact text span from snippet",
          "why": "brief explanation"
        }
      PROMPT
    end

    def build_structured_prompt(field_key, field_label, snippet, candidates, suspect_value)
      prompt = <<~PROMPT
        Extract the #{field_label} from this contract text snippet.

        Text snippet:
        #{snippet}

      PROMPT

      # Add specific instructions for numeric fields
      if [ :purchase_price, :amount, :earnest_money_amount ].include?(field_key)
        field_specific = if field_key == :earnest_money_amount
          "Earnest money is typically between $1,000 and $50,000. Look for amounts like '2,000', '5,000', '10,000', etc."
        else
          "Purchase price is typically between $100,000 and $10,000,000. Look for amounts like '900,000', '315,000', etc."
        end

        prompt += <<~PROMPT

          IMPORTANT: This is a numeric field (#{field_label}). Look for:
          - Dollar amounts (e.g., "$900,000.00", "900,000", "900000")
          - Written numbers (e.g., "Nine Hundred Thousand" = 900000, "Two Thousand" = 2000)
          - Numbers on the same line or previous line as the label
          #{field_specific}

          Return the numeric value only (no currency symbols, no commas) as a number.
          For written numbers, convert to numeric (e.g., "Nine Hundred Thousand" → 900000, "Two Thousand" → 2000).
          If you find the number, return it. If not found, return null.
        PROMPT
      end

      if suspect_value
        prompt += <<~PROMPT
          NOTE: A previous extraction attempt returned a suspect value: "#{suspect_value}"
          This appears to be a table header or unrelated text. Please find the actual value.
        PROMPT
      end

      if candidates.any?
        prompt += <<~PROMPT

          Candidate values found in the text (choose one if it matches):
          #{candidates.map.with_index { |c, i| "#{i + 1}. #{c}" }.join("\n")}

          If none of these candidates match the #{field_label}, return null.
        PROMPT
      end

      prompt += <<~PROMPT

        Return JSON with:
        - "value": the extracted value (or null if not found)
        - "span": the exact text span from the snippet where you found it
        - "why": brief explanation of your choice
      PROMPT

      prompt
    end

    def parse_llm_response(response, snippet)
      content = response.dig("choices", 0, "message", "content")
      return nil unless content

      # Try to extract JSON from response
      json_match = content.match(/\{[\s\S]*\}/)
      return nil unless json_match

      begin
        result = JSON.parse(json_match[0])
        value = result["value"]

        # Convert numeric strings to numbers for numeric fields
        # This handles cases where LLM returns "900000" as a string
        if value.is_a?(String) && value.match?(/^\d+(?:\.\d+)?$/)
          # Check if this is a numeric field by looking at the snippet context
          if snippet.match?(/purchase\s+price|earnest\s+money|amount/i)
            value = value.to_f
          end
        end

        {
          value: value,
          span: result["span"],
          why: result["why"],
          confidence: 0.7, # Lower confidence for LLM-extracted values
          source: "llm_fallback"
        }
      rescue JSON::ParserError => e
        Rails.logger.warn("LlmFallbackExtractor: Failed to parse LLM JSON response: #{e.message}")
        nil
      end
    end

    def value_exists_in_snippet?(value, snippet)
      return false unless value

      # Normalize both for comparison (case-insensitive, whitespace-tolerant)
      normalized_value = value.to_s.downcase.gsub(/\s+/, " ").strip
      normalized_snippet = snippet.downcase.gsub(/\s+/, " ")

      # Check if value appears in snippet (allowing for partial matches for addresses)
      if normalized_value.length > 20
        # For longer values (like addresses), check if key parts exist
        key_parts = normalized_value.split(/\s+/).select { |p| p.length > 3 }
        key_parts.any? { |part| normalized_snippet.include?(part) }
      else
        # For shorter values, require exact or near-exact match
        normalized_snippet.include?(normalized_value) ||
        normalized_value.split(/\s+/).all? { |word| normalized_snippet.include?(word) }
      end
    end
  end
end
