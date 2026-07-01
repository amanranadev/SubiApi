module Ai
  # Extracts primary facts from Form 21 and other forms
  # These are non-date facts like address, price, parties, etc.
  class PrimaryFactsExtractor
    require_relative "llm_fallback_extractor"

    MONEY_RE = /\$?\s*(\d{1,3}(?:,\d{3})*(?:\.\d{2})?|\d+(?:\.\d{2})?)/

    def initialize(evidence_index, knowledge_pack, ai_service: nil, evidence_resolver: nil)
      @evidence_index = evidence_index
      @knowledge_pack = knowledge_pack
      @normalized_text = evidence_index.instance_variable_get(:@normalized_text) || ""
      @llm_fallback = ai_service ? LlmFallbackExtractor.new(ai_service) : nil
      @evidence_resolver = evidence_resolver
    end

    def extract_primary_facts(canonical_text, form_detection)
      facts = []

      # Always extract Form 21 primary facts if detected
      if form_detection[:forms].any? { |f| f[:form_number] == "21" } || form_detection[:main_form]&.[](:form_number) == "21"
        facts.concat(extract_form_21_primary_facts(canonical_text))
      end

      facts
    end

    private

    def extract_form_21_primary_facts(text)
      facts = []

      # 1. Address / City / State / Zip
      address_facts = extract_address_fields(text)
      facts.concat(address_facts)

      # 1b. County (separate extraction, not from address block)
      county_fact = extract_county(text)
      facts << county_fact if county_fact

      # 2. Parcel Number
      parcel_fact = extract_parcel_number(text)
      facts << parcel_fact if parcel_fact

      # 3. Purchase Price
      price_fact = extract_purchase_price(text)
      facts << price_fact if price_fact

      # 4. Earnest Money Amount
      earnest_amount_fact = extract_earnest_money_amount(text)
      facts << earnest_amount_fact if earnest_amount_fact

      # 5. Title / Escrow Parties
      title_facts = extract_title_escrow_parties(text)
      facts.concat(title_facts)

      # 6. Brokerage + Agent + Email
      broker_facts = extract_brokerage_info(text)
      facts.concat(broker_facts)

      # 7. Included Items (checkboxes)
      items_fact = extract_included_items(text)
      facts << items_fact if items_fact

      facts
    end

    def extract_address_fields(text)
      facts = []

      # Try multiple patterns for address extraction (OCR text can have different formats)

      # Pattern 1: "Situs Address: 2442 Canyon Hills Dr, East Wenatchee, WA 98802" (from legal description)
      # Capture full address: street, city, state zip
      situs_match = text.match(/Situs\s+Address:\s*([^\n]+)/i)
      if situs_match
        address_block = situs_match[1].strip
        Rails.logger.info("PrimaryFactsExtractor: Found address via 'Situs Address' pattern: #{address_block}")
        # Parse comma-separated address
        if address_block.include?(",")
          parts = address_block.split(",").map(&:strip)
          if parts.length >= 2
            street = parts[0]
            city = parts[1] if parts.length >= 2
            if parts.length >= 3
              state_zip = parts[2]
              state_zip_match = state_zip.match(/^([A-Z]{2})\s+(\d{5}(?:-\d{4})?)$/i)
              if state_zip_match
                state = state_zip_match[1].upcase
                zip = state_zip_match[2]
              end
            end

            street = fix_address_corruption(street) if street
            if street && street.length > 5 && street.match?(/\d/)
              facts << create_fact("21", :address, "Address", street, address_block, 0.95, match_data: situs_match)
              Rails.logger.info("PrimaryFactsExtractor: Found street via Situs Address: #{street}")
            end
            if city && city.length > 1
              facts << create_fact("21", :city, "City", city, address_block, 0.95, match_data: situs_match)
            end
            if state
              facts << create_fact("21", :state, "State", state, address_block, 0.95, match_data: situs_match)
            end
            if zip
              facts << create_fact("21", :zip, "Zip", zip, address_block, 0.95, match_data: situs_match)
            end
            return facts  # Return early if we found address via Situs pattern
          end
        end
      end

      # Pattern 2: "concerning ... (the "Property")" pattern (standard Form 21 format)
      # Make pattern more flexible to handle variations, including OCR line breaks
      # Pattern: "concerning" followed by address (may span multiple lines), then "(the Property)"
      concerning_match = text.match(/concerning\s+([^\(]+?)\s*\(the\s*["']?Property["']?\)/im)

      # Pattern 3: "(the Property)" ... "concerning ..." (reversed order in OCR text)
      unless concerning_match
        concerning_match = text.match(/\(the\s*["']?Property["']?\)[^c]*(?:concerning|4\.\s*Property)[^\n]*\n[^\n]*\n?([^\n]+(?:\n[^\n]+)?)\s*(?:Zip|State|City|Address)/im)
        if concerning_match && concerning_match[1]
          # Extract the address part (should be in match[1])
          address_candidate = concerning_match[1].strip
          # Look for address pattern: number + street name
          if address_candidate.match?(/\d+\s+[A-Za-z]/)
            concerning_match = OpenStruct.new(
              begin: concerning_match.begin(1),
              end: concerning_match.end(1),
              to_s: address_candidate
            )
          else
            concerning_match = nil
          end
        end
      end

      # Pattern 4: Look for address in property table format (OCR often extracts table data)
      # Format: Address components in reverse order with labels
      # Example:
      #   98802
      #   WA
      #   Douglas
      #   East Wenatchee
      #   Canyon Hills Drive
      #   2442
      #   Zip
      #   State
      #   County
      #   City
      #   Address
      unless concerning_match
        # Look for pattern: "4. Property:" followed by address components in table format
        # Pattern: Zip, State, County, City, Street Name, Street Number, then labels
        property_table_match = text.match(/4\.\s*Property:[^\n]*(?:\n[^\n]*){0,5}\n(\d{5})\n([A-Z]{2})\n([A-Z][a-z]+(?:\s+[A-Z][a-z]+)?)\n([A-Z][a-z]+(?:\s+[A-Z][a-z]+)?)\n([A-Z][a-z]+(?:\s+(?:St|Street|Ave|Avenue|Rd|Road|Blvd|Boulevard|Ln|Lane|Dr|Drive|Ct|Court|Pl|Place|Hills|Hwy|Highway))?)\n(\d+)\n(?:Zip|State|County|City|Address)/im)
        if property_table_match
          zip = property_table_match[1].strip
          state = property_table_match[2].strip.upcase
          county = property_table_match[3].strip  # Not used but captured for context
          city = property_table_match[4].strip
          street_name = property_table_match[5].strip
          street_number = property_table_match[6].strip
          street = "#{street_number} #{street_name}"

          street = fix_address_corruption(street) if street
          if street && street.length > 5 && street.match?(/\d/)
            address_block = "#{street}, #{city}, #{state} #{zip}"
            facts << create_fact("21", :address, "Address", street, address_block, 0.9, match_data: property_table_match)
            facts << create_fact("21", :city, "City", city, address_block, 0.9, match_data: property_table_match)
            facts << create_fact("21", :state, "State", state, address_block, 0.9, match_data: property_table_match)
            facts << create_fact("21", :zip, "Zip", zip, address_block, 0.9, match_data: property_table_match)
            Rails.logger.info("PrimaryFactsExtractor: Found address via property table pattern: #{street}")
            return facts
          end
        end

        # Alternative: Look for pattern with address components on separate lines near "concerning"
        # Pattern: "concerning" followed by street number, street name, then city/state/zip
        concerning_table_match = text.match(/concerning\s+(\d+)\s+([A-Z][a-z]+(?:\s+(?:St|Street|Ave|Avenue|Rd|Road|Blvd|Boulevard|Ln|Lane|Dr|Drive|Ct|Court|Pl|Place|Hills|Hwy|Highway))?)\s*(?:\n[^\n]*){0,3}\n?([A-Z][a-z]+(?:\s+[A-Z][a-z]+)?)\s+([A-Z]{2})\s+(\d{5})/im)
        if concerning_table_match
          street_number = concerning_table_match[1].strip
          street_name = concerning_table_match[2].strip
          city = concerning_table_match[3].strip
          state = concerning_table_match[4].strip.upcase
          zip = concerning_table_match[5].strip
          street = "#{street_number} #{street_name}"

          street = fix_address_corruption(street) if street
          if street && street.length > 5 && street.match?(/\d/)
            address_block = "#{street}, #{city}, #{state} #{zip}"
            facts << create_fact("21", :address, "Address", street, address_block, 0.85, match_data: concerning_table_match)
            facts << create_fact("21", :city, "City", city, address_block, 0.85, match_data: concerning_table_match)
            facts << create_fact("21", :state, "State", state, address_block, 0.85, match_data: concerning_table_match)
            facts << create_fact("21", :zip, "Zip", zip, address_block, 0.85, match_data: concerning_table_match)
            Rails.logger.info("PrimaryFactsExtractor: Found address via concerning table pattern: #{street}")
            return facts
          end
        end
      end

      unless concerning_match
        Rails.logger.debug("PrimaryFactsExtractor: No address pattern found for address extraction")
        return facts
      end

      address_block = concerning_match.to_s.strip
      # Normalize whitespace and line breaks but preserve structure
      # Replace newlines with spaces for OCR text, then normalize multiple spaces
      address_block = address_block.gsub(/\n+/, " ").gsub(/\s+/, " ").strip

      street = nil
      city = nil
      state = nil
      zip = nil

      # Two-step parse: handle both comma-separated and space-separated addresses
      # Try comma-separated first (more common)
      if address_block.include?(",")
        parts = address_block.split(",").map(&:strip)
        if parts.length >= 3
          street = parts[0]
          city = parts[1]
          state_zip = parts[2]

          # Parse state and zip from last part
          state_zip_match = state_zip.match(/^([A-Z]{2})\s+(\d{5}(?:-\d{4})?)$/i)
          if state_zip_match
            state = state_zip_match[1].upcase
            zip = state_zip_match[2]
          else
            # Try without zip
            state_match = state_zip.match(/^([A-Z]{2})$/i)
            state = state_match[1].upcase if state_match
          end
        end
      else
        # Space-separated: <street> <city> <2-letter state> <5-digit zip>
        # Example: "123 Downtown St YourCity WA 98801"
        tokens = address_block.split(/\s+/).reject(&:empty?)
        return facts if tokens.length < 4

        # Last 2 tokens should be: state (2 letters), zip (5 digits)
        zip_token = tokens.last
        state_token = tokens[-2] if tokens.length >= 2

        # Validate state (2 letters)
        if state_token && state_token.match?(/^[A-Z]{2}$/i)
          state = state_token.upcase
        end

        # Validate zip (5 digits or 5-4)
        if zip_token && zip_token.match?(/^\d{5}(?:-\d{4})?$/)
          zip = zip_token
        end

        # Parse backwards: zip, state, then work backwards to find city and street
        # Street typically starts with a number, city is usually one word (but can be multi-word)
        if tokens.length >= 4 && state && zip
          # Remove state and zip (last 2 tokens)
          remaining_tokens = tokens[0..-3]

          # Find where street ends (first token with a number, or first 1-3 tokens)
          # Street is usually: "123 Downtown St" or "123 Main" (starts with number)
          street_end_idx = remaining_tokens.find_index { |t| t.match?(/^[A-Z][a-z]+$/i) && !t.match?(/^(St|Street|Ave|Avenue|Rd|Road|Blvd|Boulevard|Ln|Lane|Dr|Drive|Ct|Court|Pl|Place)$/i) }

          if street_end_idx && street_end_idx > 0
            # Street is tokens[0..street_end_idx-1], city is tokens[street_end_idx..-1]
            street_tokens = remaining_tokens[0...street_end_idx]
            city_tokens = remaining_tokens[street_end_idx..-1]
          else
            # Heuristic: if first token has a number, it's likely part of street
            # Try to find where street ends by looking for common street suffixes
            street_suffixes = %w[St Street Ave Avenue Rd Road Blvd Boulevard Ln Lane Dr Drive Ct Court Pl Place Way]
            street_end_idx = remaining_tokens.find_index { |t| street_suffixes.include?(t) }

            if street_end_idx
              street_tokens = remaining_tokens[0..street_end_idx]
              city_tokens = remaining_tokens[(street_end_idx + 1)..-1]
            else
              # Fallback: assume first 1-2 tokens are street (if first has number), rest is city
              if remaining_tokens[0] && remaining_tokens[0].match?(/\d/)
                # First token has number, likely street number
                if remaining_tokens.length >= 3
                  street_tokens = remaining_tokens[0..1] # e.g., "123 Downtown"
                  city_tokens = remaining_tokens[2..-1] # e.g., "St YourCity" -> but "St" should be part of street
                  # Actually, if we have "123 Downtown St YourCity", we want street="123 Downtown St", city="YourCity"
                  if remaining_tokens[1] && remaining_tokens[1].match?(/^(St|Street|Ave|Avenue|Rd|Road|Blvd|Boulevard|Ln|Lane|Dr|Drive|Ct|Court|Pl|Place)$/i)
                    street_tokens = remaining_tokens[0..1] # "123 Downtown St"
                    city_tokens = remaining_tokens[2..-1] # "YourCity"
                  else
                    street_tokens = remaining_tokens[0..1]
                    city_tokens = remaining_tokens[2..-1]
                  end
                else
                  street_tokens = [ remaining_tokens[0] ]
                  city_tokens = remaining_tokens[1..-1]
                end
              else
                # No number in first token, assume first token is street, rest is city
                street_tokens = [ remaining_tokens[0] ]
                city_tokens = remaining_tokens[1..-1]
              end
            end
          end

          street = street_tokens.join(" ") if street_tokens.any?
          city = city_tokens.join(" ") if city_tokens.any?
        end
      end

      # Fix address corruption (merged numbers from OCR/extraction)
      # Example: "1215th" -> "121 5th", "3435334365" -> "34365 34353"
      street = fix_address_corruption(street) if street

      # Create facts for parsed components
      if street && street.length > 5 && street.match?(/\d/)  # Street should have a number
        facts << create_fact("21", :address, "Address", street, address_block, 0.9, match_data: concerning_match)
        Rails.logger.info("PrimaryFactsExtractor: Found street: #{street}")
      end
      if city && city.length > 1
        facts << create_fact("21", :city, "City", city, address_block, 0.9, match_data: concerning_match)
        Rails.logger.info("PrimaryFactsExtractor: Found city: #{city}")
      end
      if state && state.length == 2
        facts << create_fact("21", :state, "State", state, address_block, 0.9, match_data: concerning_match)
        Rails.logger.info("PrimaryFactsExtractor: Found state: #{state}")
      end
      if zip && zip.match?(/^\d{5}/)
        facts << create_fact("21", :zip, "ZIP", zip, address_block, 0.9, match_data: concerning_match)
        Rails.logger.info("PrimaryFactsExtractor: Found zip: #{zip}")
      end

      # Build full address string if we parsed components
      address_fact = facts.find { |f| f[:field_key] == :address }
      city_fact = facts.find { |f| f[:field_key] == :city }
      state_fact = facts.find { |f| f[:field_key] == :state }
      zip_fact = facts.find { |f| f[:field_key] == :zip }

      if address_fact && city_fact && state_fact
        full_address = "#{address_fact[:value]}, #{city_fact[:value]}, #{state_fact[:value]}"
        full_address += " #{zip_fact[:value]}" if zip_fact
        address_fact[:value] = full_address
        Rails.logger.info("PrimaryFactsExtractor: Built full address: #{full_address}")
      elsif facts.empty?
        Rails.logger.warn("PrimaryFactsExtractor: Failed to parse address from block: #{address_block[0..100]}")
      end

      facts
    end

    def extract_county(text)
      # Anchor on "County" label, reject header values
      # Pattern: Match "County" followed by optional colon/space, then capture until newline or end of line
      # This prevents capturing multi-line field labels like "County\nZip\nState"
      county_match = text.match(/County[:\s]+([A-Za-z]+(?:\s+[A-Za-z]+)*)/i)
      if county_match && county_match[1]
        county = county_match[1].strip

        # Reject if value matches table headers or contains newlines (field labels)
        reject_values = [ "State", "Zip", "City", "Address", "State Zip", "Zip State", "Address State" ]
        reject_patterns = [
          /\n/,  # Contains newlines (field labels like "Zip\nState\nAddress")
          /^(State|Zip|City|Address|County)$/i,  # Exact match to field labels
          /State.*Zip|Zip.*State/i,  # Contains "State Zip" or "Zip State" pattern
          /^(Zip|State|City|Address)\s+(Zip|State|City|Address)/i  # Multiple field labels (e.g., "Zip State")
        ]

        # Check if county matches reject patterns
        should_reject = reject_values.include?(county) || reject_patterns.any? { |pattern| county.match?(pattern) }

        # If suspect capture detected, try LLM fallback
        if should_reject && @llm_fallback
          snippet = extract_context(county_match, text, window: 500)
          llm_result = @llm_fallback.extract_with_llm_fallback(
            :county,
            "County",
            snippet,
            suspect_value: county
          )

          if llm_result && llm_result[:value]
            return create_fact("21", :county, "County", llm_result[:value], llm_result[:span] || snippet, llm_result[:confidence] || 0.7)
          end
        end

        unless should_reject
          return create_fact("21", :county, "County", county, extract_context(county_match, text), 0.9, match_data: county_match)
        end
      end

      # Fallback 1: Look for "COUNTY OF KITTITAS" pattern in legal description
      if (m = text.match(/COUNTY\s+OF\s+([A-Z][A-Za-z]+)/))
        county_candidate = m[1].strip
        # Validate it's a reasonable county name
        if county_candidate.length > 2 && county_candidate.length < 30 &&
           !county_candidate.match?(/\b(State|Zip|Address|City|County|WA|OR|ID|MT)\b/i)
          span = extract_window_around_match(text, m, before: 150, after: 150)
          Rails.logger.info("PrimaryFactsExtractor: Found county via 'COUNTY OF' pattern: #{county_candidate}")
          return create_fact("21", :county, "County", county_candidate, span, 0.9, match_data: m)
        end
      end

      # Fallback 2: derive county from address row format
      # Look for property address line: <street> <city> <county> <state> <zip>
      # Example: "11397 Dodson Road NW   Ephrata   Grant   WA  98823" (original)
      # After canonicalization: "11397 Dodson Road NW Ephrata Grant WA 98823" (single spaces)
      # The county appears between city and state in the property table row
      # Look for lines in the property section (near "4. Property:")
      property_section = text.match(/4\.\s*Property[^\n]*(?:\n[^\n]*){0,15}/im)
      if property_section
        section_text = property_section[0]
        # Look for the table row format: city + county + state + zip
        # Pattern: find a capitalized word (city), then another capitalized word (county), then 2-letter state, then 5-digit zip
        # Use \s+ to match spaces (canonicalization normalizes multiple spaces to single spaces)
        # Try with single space first (post-canonicalization), then fallback to 2+ spaces (pre-canonicalization)
        if (m = section_text.match(/\b([A-Z][a-z]+)\s+([A-Z][a-z]+)\s+([A-Z]{2})\s+(\d{5})\b/))
          city_candidate = m[1].strip
          county_candidate = m[2].strip
          state = m[3].strip
          zip = m[4].strip

          # Validate: county should be a single capitalized word, not too long, and not be state/zip/city/address words
          # Also reject if it's part of the street address (like "Road", "NW", etc.)
          if county_candidate.length > 1 && county_candidate.length < 30 &&
             !county_candidate.match?(/\b(State|Zip|Address|City|County|#{state}|NW|NE|SW|SE|N|S|E|W|Road|Rd|Street|St|Avenue|Ave|Dodson|Downtown)\b/i) &&
             county_candidate.match?(/\A[A-Z][a-z]+\z/)
            span = extract_window_around_match(text, m, before: 150, after: 150)
            Rails.logger.info("PrimaryFactsExtractor: Found county via address row fallback: #{county_candidate}")
            return create_fact("21", :county, "County", county_candidate, span, 0.85, match_data: m)
          end
        end
      end

      nil
    end

    def fix_address_corruption(address_text)
      return address_text unless address_text.is_a?(String)

      # Fix merged numbers: "1215th" -> "121 5th"
      # Pattern: number followed by ordinal (1st, 2nd, 3rd, 4th, etc.)
      fixed = address_text
        .gsub(/(\d{1,3})(\d{1,2})(st|nd|rd|th)\b/i, '\1 \2\3')  # "1215th" -> "121 5th"
        .gsub(/(\d{5})(\d{5})/, '\1 \2')  # Split 10-digit merged numbers (heuristic)
        .gsub(/(\d+)([A-Z][a-z])/, '\1 \2')  # Separate numbers from capitalized words
        .gsub(/([a-z])([A-Z])/, '\1 \2')     # Separate camelCase
        .gsub(/\s+/, " ")                    # Normalize spaces
        .strip

      # Validate: address should have at least one number and one word
      if fixed.match?(/\d/) && fixed.match?(/[A-Za-z]{2,}/)
        Rails.logger.debug("PrimaryFactsExtractor: Fixed address corruption: '#{address_text}' -> '#{fixed}'")
        fixed
      else
        address_text  # Return original if fix looks wrong
      end
    end

    def extract_parcel_number(text)
      # Anchor exactly on "Tax Parcel No(s)." label
      # Pattern: Tax\s+Parcel\s+Nos?\.?\s*([0-9,\s]+)
      # Make pattern more flexible to handle variations
      parcel_match = text.match(/Tax\s+Parcel\s+Nos?\.?\s*[:\s]*([0-9,\s]+)/i)
      unless parcel_match
        Rails.logger.debug("PrimaryFactsExtractor: No 'Tax Parcel No' pattern found")
        return nil
      end

      # Split by comma, keep only digit strings, join
      parcel_str = parcel_match[1].strip
      parcel_parts = parcel_str.split(/[,\s]+/).map(&:strip).select { |p| p.match?(/^\d+$/) }
      return nil if parcel_parts.empty?

      parcel = parcel_parts.join(",")
      Rails.logger.info("PrimaryFactsExtractor: Found parcel number: #{parcel}")
      create_fact("21", :parcel_number, "Tax Parcel Number", parcel, extract_context(parcel_match, text), 0.9, match_data: parcel_match)
    end

    def extract_purchase_price(text)
      trace_enabled = ENV["TRACE"] == "1" || ENV["TRACE"] == "true"
      candidates = []
      rejections = []

      # 0) High-confidence pattern: "The Purchase Price shall be $ X" (WA Form 34 addendum)
      # Handle checkmark (✔) or other prefix characters before "The", use [$] instead of \$ for better compatibility
      # Pattern allows for checkmarks, spaces, and other non-word characters before "The"
      if (m = text.match(/[^\w]*The\s+Purchase\s+Price\s+shall\s+be\s+[$]\s*([\d,]+\.\d{2})/i))
        raw = m[1]
        price = raw.delete(",").to_f
        if price >= 10_000
          span = extract_window_around_match(text, m, before: 250, after: 250)
          candidates << { pattern: "shall_be", value: price, confidence: 0.98, span: span[0..200] }
          if trace_enabled
            Rails.logger.info("[TRACE] PrimaryFactsExtractor: Candidate purchase_price via 'shall be' pattern: #{price} (raw: #{raw.inspect})")
          end
          Rails.logger.info("PrimaryFactsExtractor: Found purchase price: #{price} via 'shall be' pattern")
          return create_fact("21", :purchase_price, "Purchase Price", price, span, 0.98, match_data: m)
        else
          rejections << { pattern: "shall_be", value: price, reason: "price too low: #{price} < 10_000" }
          if trace_enabled
            Rails.logger.warn("[TRACE] PrimaryFactsExtractor: 'shall be' pattern matched but price too low: #{price} < 10_000 (raw: #{raw.inspect})")
          end
        end
      elsif trace_enabled
        # Check if "shall be" text exists but pattern didn't match
        if text.match(/The\s+Purchase\s+Price\s+shall\s+be/i)
          Rails.logger.warn("[TRACE] PrimaryFactsExtractor: 'shall be' text found but pattern did not match - check for special characters")
        end
      end

      # 2) WA Form 21 fallback: item 6 patterns (run BEFORE label-based to catch direct matches)
      # Pattern A2: "6." on same line, amount may have text after (e.g., "900,000.00 Nine Hundred Thousand")
      # Also handle cases where there's lots of whitespace: "6.                     900,000.00          Nine Hundred Thousand"
      # CRITICAL: After canonicalization, spaces may be removed: "6.900,000.00" (no space after period)
      # Try this FIRST because it's more specific and reliable
      # Pattern handles both "6. 900,000.00" (with space) and "6.900,000.00" (no space after canonicalization)
      m = text.match(/^\s*6\.\s*([\d,]+\.\d{2})\s+[A-Za-z]/m)
      if m
        raw = m[1]
        price = raw.delete(",").to_f
        if price >= 10_000
          span = extract_window_around_match(text, m, before: 100, after: 150)
          candidates << { pattern: "6_with_text_after", value: price, confidence: 0.96, span: span[0..200] }
          if trace_enabled
            Rails.logger.info("[TRACE] PrimaryFactsExtractor: Candidate purchase_price via '6. with text after': #{price}")
          end
          Rails.logger.info("PrimaryFactsExtractor: Found purchase price: #{price} via Form 21 item 6 (with text after)")
          return create_fact("21", :purchase_price, "Purchase Price", price, span, 0.96, match_data: m)
        else
          rejections << { pattern: "6_with_text_after", value: price, reason: "price too low: #{price} < 10_000" }
        end
      end

      # Pattern A3: "6." with lots of whitespace before amount (handles "6.                     900,000.00")
      # Use a more flexible pattern that allows any amount of whitespace
      # This matches when amount is followed by whitespace and then newline/end (not text)
      # Also handles "6.900,000.00" (no space after canonicalization)
      m = text.match(/^\s*6\.\s*([\d,]+\.\d{2})(?:\s+$|\s+[^A-Za-z])/m)
      if m
        raw = m[1]
        price = raw.delete(",").to_f
        if price >= 10_000
          span = extract_window_around_match(text, m, before: 100, after: 150)
          candidates << { pattern: "6_flexible_whitespace", value: price, confidence: 0.95, span: span[0..200] }
          if trace_enabled
            Rails.logger.info("[TRACE] PrimaryFactsExtractor: Candidate purchase_price via '6. flexible whitespace': #{price}")
          end
          Rails.logger.info("PrimaryFactsExtractor: Found purchase price: #{price} via Form 21 item 6 (flexible whitespace)")
          return create_fact("21", :purchase_price, "Purchase Price", price, span, 0.95, match_data: m)
        else
          rejections << { pattern: "6_flexible_whitespace", value: price, reason: "price too low: #{price} < 10_000" }
        end
      end

      # 1) Try existing approach: find "Purchase Price:" label and extract nearby
      # IMPORTANT: Scan all matches and pick the Form 21 one (not addenda)
      matches = []
      text.to_enum(:scan, /Purchase\s+Price:\s*\$/i).each do
        matches << Regexp.last_match
      end

      price_label_match = if matches.any?
        # Score matches: prefer Form 21 context (near Title Insurance, Closing Agent, Earnest Money)
        matches.min_by do |m|
          snippet = extract_window_around_match(text, m, before: 600, after: 600)
          score = 0
          score -= 50 if snippet.match?(/Title\s+Insurance\s+Company/i)
          score -= 30 if snippet.match?(/Closing\s+Agent/i)
          score -= 30 if snippet.match?(/Earnest\s+Money/i)
          score -= 20 if snippet.match?(/Residential\s+Purchase\s+and\s+Sale\s+Agreement/i)
          score
        end
      else
        nil
      end

      if price_label_match
        snippet = extract_window_around_match(text, price_label_match, before: 250, after: 250)
        money = extract_money_from_snippet(snippet)
        if money
          # extract_money_from_snippet returns cleaned string (commas already removed)
          # But handle case where it might still have commas from original extraction
          price = money.to_s.gsub(/[,\s]/, "").to_f
          if price >= 10_000
            Rails.logger.info("PrimaryFactsExtractor: Found purchase price: #{price} via label (raw: #{money.inspect})")
            return create_fact("21", :purchase_price, "Purchase Price", price, snippet, 0.9, match_data: price_label_match)
          else
            if trace_enabled
              Rails.logger.warn("[TRACE] PrimaryFactsExtractor: Label pattern found money but price too low: #{price} < 10_000 (raw: #{money.inspect})")
            end
          end
        elsif trace_enabled
          Rails.logger.warn("[TRACE] PrimaryFactsExtractor: Label pattern matched but extract_money_from_snippet returned nil")
        end
      end

      # Pattern B: "6." on same line as value, but value appears BEFORE "Purchase Price:" label
      # This handles: "6. 900,000.00\nPurchase Price: $ ________"
      if (price_label_idx = text.index(/Purchase\s+Price:\s*\$/i))
        # Look backwards from "Purchase Price:" label for "6." and amount
        lookback_start = [ price_label_idx - 500, 0 ].max
        lookback_text = text[lookback_start...price_label_idx]

        # Find "6." in the lookback area
        if (six_match = lookback_text.match(/6\.\s+([\d,]+\.\d{2})/))
          raw = six_match[1]
          price = raw.delete(",").to_f
          if price >= 10_000
            # Verify this is the Form 21 section (not an addendum)
            context = text[[ price_label_idx - 600, 0 ].max...[ price_label_idx + 200, text.length ].min]
            if context.match?(/Earnest\s+Money|Title\s+Insurance|Closing\s+Agent/i)
              span = text[[ price_label_idx - 300, 0 ].max...[ price_label_idx + 100, text.length ].min]
              Rails.logger.info("PrimaryFactsExtractor: Found purchase price: #{price} via Form 21 item 6 (before label)")
              return create_fact("21", :purchase_price, "Purchase Price", price, span, 0.97, match_data: six_match)
            end
          end
        end
      end

      # Pattern C: standalone "6" line; value often appears in preceding table row
      lines = text.split("\n")
      six_idx = lines.index { |ln| ln.strip.match?(/\A6\.?\z/) }
      if six_idx
        # Search upward more lines (PDF tables can have value 5-10 lines above)
        lookback = lines[[ six_idx - 10, 0 ].max...six_idx].join("\n")
        money = extract_money_from_snippet(lookback)

        if money
          # extract_money_from_snippet returns a string (raw money value)
          price = money.gsub(/[,\s]/, "").to_f
          if price >= 10_000
            span = lookback + "\n" + lines[six_idx, 4].to_a.join("\n")
            Rails.logger.info("PrimaryFactsExtractor: Found purchase price: #{price} via Form 21 item 6 (standalone)")
            return create_fact("21", :purchase_price, "Purchase Price", price, span, 0.95, match_data: nil)
          end
        end

        # Also check the line immediately after "6" (sometimes value is below)
        if six_idx < lines.length - 1
          next_line = lines[six_idx + 1]
          if (money_match = next_line.match(/([\d,]+\.\d{2})/))
            price = money_match[1].delete(",").to_f
            if price >= 10_000
              span = lines[[ six_idx - 2, 0 ].max..[ six_idx + 2, lines.length - 1 ].min].join("\n")
              Rails.logger.info("PrimaryFactsExtractor: Found purchase price: #{price} via Form 21 item 6 (line after)")
              return create_fact("21", :purchase_price, "Purchase Price", price, span, 0.94, match_data: nil)
            end
          end
        end
      end

      # LLM fallback if all deterministic methods fail
      if @llm_fallback
        # Find "Purchase Price" context for LLM
        price_context = text.match(/Purchase\s+Price[:\s]*/i)
        if price_context
          snippet = extract_window_around_match(text, price_context, before: 400, after: 400)
          if trace_enabled
            Rails.logger.info("[TRACE] PrimaryFactsExtractor: Attempting LLM fallback for purchase_price")
            Rails.logger.info("[TRACE] PrimaryFactsExtractor: Candidates: #{candidates.inspect}")
            Rails.logger.info("[TRACE] PrimaryFactsExtractor: Rejections: #{rejections.inspect}")
          end
          llm_result = @llm_fallback.extract_with_llm_fallback(
            :purchase_price,
            "Purchase Price",
            snippet,
            suspect_value: nil
          )
          if llm_result && llm_result[:value] && llm_result[:value] >= 10_000
            Rails.logger.info("PrimaryFactsExtractor: Found purchase price: #{llm_result[:value]} via LLM fallback")
            return create_fact("21", :purchase_price, "Purchase Price", llm_result[:value], llm_result[:span] || snippet, llm_result[:confidence] || 0.7, match_data: price_context)
          elsif trace_enabled
            Rails.logger.warn("[TRACE] PrimaryFactsExtractor: LLM fallback failed - llm_result: #{llm_result.inspect}")
          end
        elsif trace_enabled
          Rails.logger.warn("[TRACE] PrimaryFactsExtractor: No 'Purchase Price' context found for LLM fallback")
        end
      elsif trace_enabled
        Rails.logger.warn("[TRACE] PrimaryFactsExtractor: LLM fallback not available")
        Rails.logger.warn("[TRACE] PrimaryFactsExtractor: Final candidates: #{candidates.inspect}")
        Rails.logger.warn("[TRACE] PrimaryFactsExtractor: Final rejections: #{rejections.inspect}")
      end

      nil
    end

    def extract_earnest_money_amount(text)
      trace_enabled = ENV["TRACE"] == "1" || ENV["TRACE"] == "true"
      candidates = []
      rejections = []

      # 0) High-confidence pattern: "7. 2,000.00" on its own line (explicit Form 21 capture)
      # Also handle "7" without period and money on same or previous line
      # Pattern 0c: "7." followed by amount, with optional whitespace (canonicalization may remove spaces)
      # Handles both "7. 2,000.00", "7.                    2,000.00", and "7.2,000.00" (after canonicalization)
      if (m = text.match(/^\s*7\.\s*([\d,]+\.\d{2})(?:\s*$|\s+[^A-Za-z]|\s*[A-Z])/m))
        earnest = m[1].delete(",").to_f
        if earnest >= 100 && earnest < 100_000
          span = extract_window_around_match(text, m, before: 250, after: 250)
          if trace_enabled
            Rails.logger.info("[TRACE] PrimaryFactsExtractor: Candidate earnest_money via '7.' pattern: #{earnest} (raw: #{m[1].inspect})")
          end
          candidates << { pattern: "7_explicit", value: earnest, confidence: 0.97, span: span[0..200] }
          Rails.logger.info("PrimaryFactsExtractor: Found earnest money: #{earnest} via explicit 7. pattern")
          return create_fact("21", :earnest_money_amount, "Earnest Money", earnest, span, 0.97, match_data: m)
        else
          rejections << { pattern: "7_explicit", value: earnest, reason: "out of range: #{earnest} (expected 100-100000)" }
          if trace_enabled
            Rails.logger.warn("[TRACE] PrimaryFactsExtractor: '7.' pattern matched but earnest out of range: #{earnest} (raw: #{m[1].inspect})")
          end
        end
      elsif trace_enabled
        # Check if "7." text exists but pattern didn't match
        if text.match(/^\s*7\./m)
          Rails.logger.warn("[TRACE] PrimaryFactsExtractor: '7.' text found but pattern did not match - check format")
        end
      end

      # 0b) Pattern: "7" on its own line followed by money on same line (no period)
      if (m = text.match(/^\s*7\s+([\d,]+\.\d{2})\s*$/m))
        earnest = m[1].delete(",").to_f
        if earnest >= 100 && earnest < 100_000
          span = extract_window_around_match(text, m, before: 250, after: 250)
          candidates << { pattern: "7_no_period", value: earnest, confidence: 0.96, span: span[0..200] }
          if trace_enabled
            Rails.logger.info("[TRACE] PrimaryFactsExtractor: Candidate earnest_money via '7 no period': #{earnest}")
          end
          Rails.logger.info("PrimaryFactsExtractor: Found earnest money: #{earnest} via '7' pattern (no period)")
          return create_fact("21", :earnest_money_amount, "Earnest Money", earnest, span, 0.96, match_data: m)
        else
          rejections << { pattern: "7_no_period", value: earnest, reason: "out of range: #{earnest} (expected 100-100000)" }
        end
      end

      # 0c) Pattern: "7." with lots of whitespace before amount (handles "7.                    2,000.00")
      # Match when amount is followed by whitespace and then newline/end (not text)
      # Also handle case where amount is directly followed by newline
      m = text.match(/^\s*7\.\s+([\d,]+\.\d{2})(?:\s*$|\s+[^A-Za-z])/m)
      if m
        raw = m[1]
        earnest = raw.delete(",").to_f
        if earnest >= 100 && earnest < 100_000
          span = extract_window_around_match(text, m, before: 100, after: 150)
          candidates << { pattern: "7_flexible_whitespace", value: earnest, confidence: 0.95, span: span[0..200] }
          if trace_enabled
            Rails.logger.info("[TRACE] PrimaryFactsExtractor: Candidate earnest_money via '7. flexible whitespace': #{earnest}")
          end
          Rails.logger.info("PrimaryFactsExtractor: Found earnest money: #{earnest} via Form 21 item 7 (flexible whitespace)")
          return create_fact("21", :earnest_money_amount, "Earnest Money Amount", earnest, span, 0.95, match_data: m)
        else
          rejections << { pattern: "7_flexible_whitespace", value: earnest, reason: "out of range: #{earnest} (expected 100-100000)" }
        end
      end

      # 1) Try existing approach: find "Earnest Money:" label and extract nearby
      # IMPORTANT: Scan all matches and pick the Form 21 one (not addenda)
      matches = []
      text.to_enum(:scan, /Earnest\s+Money[:\s]*/i).each do
        matches << Regexp.last_match
      end

      earnest_label_match = if matches.any?
        # Score matches: prefer Form 21 context (near Purchase Price, Closing Agent, Form 21)
        matches.min_by do |m|
          snippet = extract_window_around_match(text, m, before: 600, after: 600)
          score = 0
          score -= 50 if snippet.match?(/Purchase\s+Price/i)
          score -= 30 if snippet.match?(/Closing\s+Agent/i)
          score -= 20 if snippet.match?(/Form\s+21/i)
          score
        end
      else
        nil
      end

      if earnest_label_match
        snippet = extract_window_around_match(text, earnest_label_match, before: 250, after: 250)
        money = extract_money_from_snippet(snippet)
        if money
          # extract_money_from_snippet returns cleaned string (commas already removed)
          # But handle case where it might still have commas from original extraction
          earnest = money.to_s.gsub(/[,\s]/, "").to_f
          if earnest >= 100 && earnest < 100_000
            Rails.logger.info("PrimaryFactsExtractor: Found earnest money: #{earnest} via label (raw: #{money.inspect})")
            return create_fact("21", :earnest_money_amount, "Earnest Money Amount", earnest, snippet, 0.9, match_data: earnest_label_match)
          else
            if trace_enabled
              Rails.logger.warn("[TRACE] PrimaryFactsExtractor: Label pattern found money but earnest out of range: #{earnest} (raw: #{money.inspect})")
            end
          end
        elsif trace_enabled
          Rails.logger.warn("[TRACE] PrimaryFactsExtractor: Label pattern matched but extract_money_from_snippet returned nil")
        end
      end

      # 1b) Pattern for OCR text: "7. Earnest Money: $ 5,150.00" (all on one line)
      # This handles cases where OCR puts item number, label, and amount together
      if (m = text.match(/^\s*7\.\s+Earnest\s+Money:\s*\$?\s*([\d,]+\.\d{2})/im))
        raw = m[1]
        earnest = raw.delete(",").to_f
        if earnest >= 100 && earnest < 100_000
          span = extract_window_around_match(text, m, before: 100, after: 150)
          Rails.logger.info("PrimaryFactsExtractor: Found earnest money: #{earnest} via '7. Earnest Money:' pattern (OCR)")
          return create_fact("21", :earnest_money_amount, "Earnest Money Amount", earnest, span, 0.96, match_data: m)
        end
      end

      # 2) WA Form 21 fallback: item 7 may appear as "7." OR a standalone "7" line
      # Pattern A: "7. 9,000.00" (inline on same line, with potentially large whitespace)
      m = text.match(/^\s*7\.\s+([\d,]+\.\d{2})\s/m)
      if m
        raw = m[1]
        earnest = raw.delete(",").to_f
        if earnest >= 100 && earnest < 100_000
          span = extract_window_around_match(text, m, before: 100, after: 150)
          Rails.logger.info("PrimaryFactsExtractor: Found earnest money: #{earnest} via Form 21 item 7 (inline with whitespace)")
          return create_fact("21", :earnest_money_amount, "Earnest Money Amount", earnest, span, 0.95, match_data: m)
        end
      end

      # Pattern A2: "7." on same line, amount may have text after
      m = text.match(/^\s*7\.\s+([\d,]+\.\d{2})\s+[A-Za-z]/m)
      if m
        raw = m[1]
        earnest = raw.delete(",").to_f
        if earnest >= 100 && earnest < 100_000
          span = extract_window_around_match(text, m, before: 100, after: 150)
          Rails.logger.info("PrimaryFactsExtractor: Found earnest money: #{earnest} via Form 21 item 7 (with text after)")
          return create_fact("21", :earnest_money_amount, "Earnest Money Amount", earnest, span, 0.96, match_data: m)
        end
      end

      # Pattern B: "7." on same line as value, but value appears BEFORE "Earnest Money:" label
      # This handles: "7. 9,000.00\nEarnest Money: $ ________"
      if (earnest_label_idx = text.index(/Earnest\s+Money:\s*\$/i))
        # Look backwards from "Earnest Money:" label for "7." and amount
        lookback_start = [ earnest_label_idx - 500, 0 ].max
        lookback_text = text[lookback_start...earnest_label_idx]

        # Find "7." in the lookback area
        if (seven_match = lookback_text.match(/7\.\s+([\d,]+\.\d{2})/))
          raw = seven_match[1]
          earnest = raw.delete(",").to_f
          if earnest >= 100 && earnest < 100_000
            # Verify this is the Form 21 section (not an addendum)
            context = text[[ earnest_label_idx - 600, 0 ].max...[ earnest_label_idx + 200, text.length ].min]
            if context.match?(/Purchase\s+Price|Title\s+Insurance|Closing\s+Agent/i)
              span = text[[ earnest_label_idx - 300, 0 ].max...[ earnest_label_idx + 100, text.length ].min]
              Rails.logger.info("PrimaryFactsExtractor: Found earnest money: #{earnest} via Form 21 item 7 (before label)")
              return create_fact("21", :earnest_money_amount, "Earnest Money Amount", earnest, span, 0.97, match_data: seven_match)
            end
          end
        end
      end

      # Pattern C: standalone "7" line; value often appears in preceding table row
      lines = text.split("\n")
      seven_idx = lines.index { |ln| ln.strip.match?(/\A7\.?\z/) }
      if seven_idx
        # Search upward more lines (PDF tables can have value 5-10 lines above)
        lookback = lines[[ seven_idx - 10, 0 ].max...seven_idx].join("\n")
        money = extract_money_from_snippet(lookback)

        if money
          # extract_money_from_snippet returns a string (raw money value)
          earnest = money.gsub(/[,\s]/, "").to_f
          if earnest >= 100 && earnest < 100_000
            span = lookback + "\n" + lines[seven_idx, 5].to_a.join("\n")
            Rails.logger.info("PrimaryFactsExtractor: Found earnest money: #{earnest} via Form 21 item 7 (standalone)")
            return create_fact("21", :earnest_money_amount, "Earnest Money Amount", earnest, span, 0.95, match_data: nil)
          end
        end

        # Also check the line immediately after "7" (sometimes value is below)
        if seven_idx < lines.length - 1
          next_line = lines[seven_idx + 1]
          if (money_match = next_line.match(/([\d,]+\.\d{2})/))
            earnest = money_match[1].delete(",").to_f
            if earnest >= 100 && earnest < 100_000
              span = lines[[ seven_idx - 2, 0 ].max..[ seven_idx + 2, lines.length - 1 ].min].join("\n")
              Rails.logger.info("PrimaryFactsExtractor: Found earnest money: #{earnest} via Form 21 item 7 (line after)")
              return create_fact("21", :earnest_money_amount, "Earnest Money Amount", earnest, span, 0.94, match_data: nil)
            end
          end
        end
      end

      # LLM fallback if all deterministic methods fail
      if @llm_fallback
        # Find "Earnest Money" context for LLM
        earnest_context = text.match(/Earnest\s+Money[:\s]*/i)
        if earnest_context
          snippet = extract_window_around_match(text, earnest_context, before: 300, after: 300)
          if trace_enabled
            Rails.logger.info("[TRACE] PrimaryFactsExtractor: Attempting LLM fallback for earnest_money_amount")
            Rails.logger.info("[TRACE] PrimaryFactsExtractor: Candidates: #{candidates.inspect}")
            Rails.logger.info("[TRACE] PrimaryFactsExtractor: Rejections: #{rejections.inspect}")
          end
          llm_result = @llm_fallback.extract_with_llm_fallback(
            :earnest_money_amount,
            "Earnest Money Amount",
            snippet,
            suspect_value: nil
          )
          if llm_result && llm_result[:value] && llm_result[:value] >= 100 && llm_result[:value] < 100_000
            Rails.logger.info("PrimaryFactsExtractor: Found earnest money: #{llm_result[:value]} via LLM fallback")
            return create_fact("21", :earnest_money_amount, "Earnest Money Amount", llm_result[:value], llm_result[:span] || snippet, llm_result[:confidence] || 0.7, match_data: earnest_context)
          elsif trace_enabled
            Rails.logger.warn("[TRACE] PrimaryFactsExtractor: LLM fallback failed - llm_result: #{llm_result.inspect}")
          end
        elsif trace_enabled
          Rails.logger.warn("[TRACE] PrimaryFactsExtractor: No 'Earnest Money' context found for LLM fallback")
        end
      elsif trace_enabled
        Rails.logger.warn("[TRACE] PrimaryFactsExtractor: LLM fallback not available")
        Rails.logger.warn("[TRACE] PrimaryFactsExtractor: Final candidates: #{candidates.inspect}")
        Rails.logger.warn("[TRACE] PrimaryFactsExtractor: Final rejections: #{rejections.inspect}")
      end

      nil
    end

    def extract_title_escrow_parties(text)
      facts = []

      # Title Insurance Company - label-anchored same-line capture
      # Pattern: "9. Title Insurance Company: Pioneer Title & Escrow"
      title_match = text.match(/(?:^\d+\.\s*)?Title\s+Insurance\s+Company[:\s]*([^\n]{0,150})/i)
      if title_match
        title_co = clean_value(title_match[1])
        if title_co.nil? || title_co.empty? || title_co.match?(/^_+$/)
          title_co = previous_meaningful_line(text, title_match.begin(0))
        end
        if title_co && title_co.length >= 3
          Rails.logger.info("PrimaryFactsExtractor: Found title company: #{title_co}")
          facts << create_fact("21", :title_company, "Title Insurance Company", title_co, extract_context(title_match, text), 0.9, match_data: title_match)
        elsif @llm_fallback
          snippet = extract_context(title_match, text, window: 300)
          llm_result = @llm_fallback.extract_with_llm_fallback(
            :title_company,
            "Title Insurance Company",
            snippet,
            suspect_value: title_co
          )
          if llm_result && llm_result[:value]
            Rails.logger.info("PrimaryFactsExtractor: Found title company via LLM: #{llm_result[:value]}")
            facts << create_fact("21", :title_company, "Title Insurance Company", llm_result[:value], llm_result[:span] || snippet, llm_result[:confidence] || 0.7)
          end
        else
          Rails.logger.debug("PrimaryFactsExtractor: No 'Title Insurance Company' pattern found")
        end
      else
        Rails.logger.debug("PrimaryFactsExtractor: No 'Title Insurance Company' pattern found")
      end

      # Closing Agent - MUST be from Form 21 section 10, not Earnest Money section
      # Pattern: "10. Closing Agent:" (anchored to section number)
      closing_agent_match = text.match(/^\s*10\.\s*Closing\s+Agent[:\s]*([^\n]{0,200})/m) ||
                            text.match(/^\s*Closing\s+Agent:\s*_+\s*$/m)
      if closing_agent_match
        closing_agent = clean_value(closing_agent_match[1])

        # If blank/underscores, try previous meaningful line
        if closing_agent.nil? || closing_agent.empty? || closing_agent.match?(/^_+$/)
          closing_agent = previous_meaningful_line(text, closing_agent_match.begin(0))
        end

        # CRITICAL: Reject if it contains "Earnest Money" context (guardrail)
        span = extract_context(closing_agent_match, text)
        if span =~ /Earnest\s+Money/i
          Rails.logger.warn("PrimaryFactsExtractor: Rejected closing agent candidate from Earnest Money section")
        elsif closing_agent && closing_agent.length >= 3
          Rails.logger.info("PrimaryFactsExtractor: Found closing agent: #{closing_agent}")
          facts << create_fact("21", :closing_agent, "Closing Agent", closing_agent, span, 0.9, match_data: closing_agent_match)
        end
      else
        Rails.logger.debug("PrimaryFactsExtractor: No 'Closing Agent' pattern found (section 10)")
      end

      # Escrow Agent - label-anchored same-line capture
      escrow_agent_match = text.match(/(?:^\d+\.\s*)?Escrow\s+Agent[:\s]*([^\n]{0,150})/i)
      if escrow_agent_match && escrow_agent_match[1]
        escrow_agent = escrow_agent_match[1].strip

        # Clean up checkbox artifacts and non-printable characters
        escrow_agent = escrow_agent.gsub(/[☐☒✘✓✔]/u, "")  # Remove checkbox glyphs
        escrow_agent = escrow_agent.gsub(/[^\x20-\x7E\u00A0-\uFFFF]/, " ")  # Remove non-printable chars
        escrow_agent = escrow_agent.gsub(/\s+/, " ").strip  # Collapse whitespace

        # Reject if contains only artifacts, underscores, or is placeholder
        if escrow_agent.length < 3 || escrow_agent.match?(/^[;\s_]+$/) || escrow_agent.match?(/^_{3,}$/)
          # Suspect capture - try LLM fallback
          if @llm_fallback
            snippet = extract_context(escrow_agent_match, text, window: 300)
            llm_result = @llm_fallback.extract_with_llm_fallback(
              :escrow_agent,
              "Escrow Agent",
              snippet,
              suspect_value: escrow_agent
            )
            if llm_result && llm_result[:value]
              Rails.logger.info("PrimaryFactsExtractor: Found escrow agent via LLM: #{llm_result[:value]}")
              facts << create_fact("21", :escrow_agent, "Escrow Agent", llm_result[:value], llm_result[:span] || snippet, llm_result[:confidence] || 0.7)
            end
          else
            Rails.logger.debug("PrimaryFactsExtractor: Rejected escrow agent candidate '#{escrow_agent_match[1]}' - contains only artifacts")
          end
        else
          Rails.logger.info("PrimaryFactsExtractor: Found escrow agent: #{escrow_agent}")
          facts << create_fact("21", :escrow_agent, "Escrow Agent", escrow_agent, extract_context(escrow_agent_match, text), 0.9, match_data: escrow_agent_match)
        end
      else
        Rails.logger.debug("PrimaryFactsExtractor: No 'Escrow Agent' pattern found")
      end

      facts
    end

    def extract_brokerage_info(text)
      facts = []

      # WA Form 21 often uses a table header without colon:
      # "Buyer Brokerage Firm MLS Office No." with values on nearby lines
      brokerage = extract_value_near_header(text, /Buyer\s+Brokerage\s+Firm/i, reject: [ "MLS", "Office", "No", "Firm" ])
      if brokerage && valid_brokerage_name?(brokerage)
        Rails.logger.info("PrimaryFactsExtractor: Found buyer brokerage: #{brokerage}")
        facts << create_fact("21", :buyer_brokerage, "Buyer Brokerage Firm", brokerage, brokerage, 0.85)
      else
        Rails.logger.debug("PrimaryFactsExtractor: Rejected buyer brokerage candidate '#{brokerage}' - invalid format")
      end

      broker = extract_value_near_header(text, /Buyer\s+Broker\s*\(Print\)/i, reject: [ "MLS", "LAG", "No", "Buyer", "Broker" ])
      if broker && valid_broker_name?(broker)
        Rails.logger.info("PrimaryFactsExtractor: Found buyer broker: #{broker}")
        facts << create_fact("21", :buyer_broker_name, "Buyer Broker", broker, broker, 0.85)
      else
        Rails.logger.debug("PrimaryFactsExtractor: Rejected buyer broker candidate '#{broker}' - invalid format")
      end

      # Firm Document E-mail Address
      email_match = text.match(/Firm\s+Document\s+E-?mail\s+Address[:\s]*([^\s@]+@[^\s@]+\.[^\s@]+)/i)
      if email_match && email_match[1]
        email = email_match[1].strip
        facts << create_fact("21", :broker_email, "Broker Email", email, extract_context(email_match, text), 0.9, match_data: email_match)
      end

      # Office MLS Number
      mls_match = text.match(/Office\s+MLS\s+Number[:\s]*(\d+)/i)
      if mls_match && mls_match[1]
        mls = mls_match[1].strip
        facts << create_fact("21", :office_mls_number, "Office MLS Number", mls, extract_context(mls_match, text), 0.9, match_data: mls_match)
      end

      facts
    end

    def extract_included_items(text)
      # Find "Included Items:" section - scan until "Purchase Price" (end of paragraph)
      items_start_match = text.match(/Included\s+Items[:\s]*/i)
      return nil unless items_start_match

      items_start_pos = items_start_match.end(0)
      # Find end of paragraph (usually before "Purchase Price")
      purchase_price_match = text.match(/Purchase\s+Price/i)
      items_end_pos = purchase_price_match ? purchase_price_match.begin(0) : [ items_start_pos + 800, text.length ].min

      items_section = text[items_start_pos...items_end_pos]

      # List of possible items (matching Form 21 format)
      item_labels = [
        "refrigerator", "stove", "range", "washer", "dryer", "dishwasher",
        "microwave", "fireplace insert", "wood stove", "satellite dish",
        "security system", "hot tub", "camera", "speaker", "TV", "generator"
      ]

      included_items = []

      item_labels.each do |item|
        # Look for checked items: ☒, ✘, X, ✓, or checkmark symbols near the item name
        # Pattern: checked glyph followed by item, or item followed by checked glyph
        item_pattern = /[☒✘X✓✔]\s*#{item}|#{item}[^;]*?[☒✘X✓✔]/i

        if items_section.match?(item_pattern)
          included_items << item
        end
      end

      return nil if included_items.empty?

      create_fact("21", :included_items, "Included Items", included_items.join(", "), items_section, 0.8)
    end

                def create_fact(form_number, field_key, field_label, value, raw_text_span, confidence, match_data: nil)
                  # Normalize form_number to form_code (remove "Form " prefix)
                  normalized_form_number = form_number.to_s.gsub(/^Form\s+/i, "").strip
                  form_code = normalized_form_number || form_number

                  page = estimate_page_from_text(raw_text_span)

                  evidence_anchors = []
                  if @evidence_resolver && match_data
                    evidence_anchors = @evidence_resolver.resolve_evidence_for_match(
                      match_data,
                      @normalized_text,
                      extractor: "primary_fact_extraction",
                      page: page
                    )
                  end

                  fact = {
                    form_number: form_number,
                    field_key: field_key,
                    field_label: field_label,
                    value: value,
                    raw_text_span: raw_text_span.is_a?(String) ? raw_text_span[0..200] : raw_text_span.to_s[0..200],
                    page: page,
                    form_code: form_code,  # Always populated
                    confidence: confidence,
                    source: "primary_fact_extraction"
                  }

                  fact[:evidence] = evidence_anchors.map(&:to_hash) if evidence_anchors.any?
                  fact
                end

    def clean_field(s)
      s.to_s
        .gsub(/[☐☒✘✓✔]/u, "")
        .gsub(/[^\x20-\x7E\u00A0-\uFFFF]/, " ")
        .gsub(/\s+/, " ")
        .strip
    end

    def clean_value(v)
      return nil unless v
      x = v.to_s
      x = x.gsub(/^\s*\d+\.\s*/, "")  # Remove leading section numbers like "9. " or "10. "
      x = x.gsub(/[☐☒✘✓✔]/u, "")
      x = x.gsub(/[^\x20-\x7E\u00A0-\uFFFF]/, " ")
      x = x.gsub(/\s+/, " ").strip
      x
    end

    def extract_window_around_match(text, match, before:, after:)
      s = [ match.begin(0) - before, 0 ].max
      e = [ match.end(0) + after, text.length ].min
      text[s...e]
    end

    def extract_money_from_snippet(snippet)
      return nil unless snippet

      # Find all money candidates in the snippet
      candidates = []
      snippet.to_enum(:scan, MONEY_RE).each do
        m = Regexp.last_match
        raw = m[1]
        next unless raw

        # Handle format like "6.900,000.00" where "6." is item number followed by amount
        # The regex captures "900,000.00" but we need to handle cases where it captured "6.900,000.00"
        cleaned = raw.gsub(/[,\s]/, "")

        # If format is like "6.900000" (single digit, period, then amount), extract amount part
        if cleaned.match?(/^\d\.(\d+)$/)
          cleaned = cleaned.match(/^\d\.(\d+)$/)[1]
        end

        val = cleaned.to_f
        # Skip if value is too small (likely not the right amount)
        # For purchase price, minimum should be higher
        next if val < 100
        # Calculate position relative to snippet start
        pos = m.begin(0)
        candidates << { value: val, raw: cleaned, position: pos, original: raw }
      end

      return nil if candidates.empty?

      # Find the label position in snippet
      label_pos = snippet.length
      if (label_match = snippet.match(/(?:Purchase\s+Price|Earnest\s+Money)/i))
        label_pos = label_match.begin(0)
      end

      # Prefer money BEFORE the label (common in PDFs where value is on line above)
      before_label = candidates.select { |c| c[:position] < label_pos }
      if before_label.any?
        # For purchase price, prefer the largest value; for earnest money, any reasonable value
        chosen = before_label.max_by { |c| c[:value] }
        Rails.logger.debug("PrimaryFactsExtractor: Selected money value #{chosen[:value]} from position #{chosen[:position]} (before label at #{label_pos})")
        return chosen[:raw]
      end

      # Fallback: return largest value overall
      chosen = candidates.max_by { |c| c[:value] }
      Rails.logger.debug("PrimaryFactsExtractor: Selected money value #{chosen[:value]} from position #{chosen[:position]} (fallback)")
      chosen[:raw]
    end

    def previous_meaningful_line(text, pos)
      lines = text[0...pos].split("\n")
      lines.reverse_each do |ln|
        v = clean_value(ln)
        next if v.nil? || v.empty?
        next if v.match?(/^(Buyer|Seller|MLS|Office|No\.|Address|City|State|Zip)/i)
        next if v.match?(/^_{3,}$/)
        return v
      end
      nil
    end

    def extract_value_near_header(text, header_re, reject: [])
      m = text.match(header_re)
      return nil unless m

      header_pos = m.begin(0)
      header_end = m.end(0)

      # PRIORITY 1: Look AFTER the header first (most reliable for table layouts)
      # Check lines after the header up to 300 chars
      after_window = text[header_end, 300]
      if after_window
        after_lines = after_window.split("\n").map { |l| clean_value(l) }.compact
        after_lines.each do |ln|
          next if ln.length < 3
          next if reject.any? { |r| ln.include?(r) }
          next if ln.match?(/^(Buyer|Seller|MLS|Office|No\.|Address|City|State|Zip)/i)
          next if ln.match?(/^_{3,}$/)
          # Reject lines that look like included items (appliances, checkboxes)
          next if ln.match?(/washer|dryer|dishwasher|refrigerator|stove|microwave|fireplace|satellite|security|hot tub|camera|speaker|TV|generator/i)
          next if ln.match?(/✘|☒|☐|✓|✔/) # Reject checkbox markers
          return ln
        end
      end

      # PRIORITY 2: Look BEFORE the header (fallback, but be more selective)
      # Only look back 200 chars to avoid picking up unrelated sections
      before_window = text[[ header_pos - 200, 0 ].max, 200]
      if before_window
        before_lines = before_window.split("\n").map { |l| clean_value(l) }.compact.reverse
        before_lines.each do |ln|
          next if ln.length < 3
          next if reject.any? { |r| ln.include?(r) }
          next if ln.match?(/^(Buyer|Seller|MLS|Office|No\.|Address|City|State|Zip)/i)
          next if ln.match?(/^_{3,}$/)
          # Reject lines that look like included items (appliances, checkboxes)
          next if ln.match?(/washer|dryer|dishwasher|refrigerator|stove|microwave|fireplace|satellite|security|hot tub|camera|speaker|TV|generator/i)
          next if ln.match?(/✘|☒|☐|✓|✔/) # Reject checkbox markers
          # Reject if it's clearly from "Included Items" section
          next if ln.match?(/Included Items|Specific Term.*5/i)
          return ln
        end
      end

      nil
    end

    def valid_brokerage_name?(value)
      return false unless value
      s = value.to_s.strip

      # Reject if too short
      return false if s.length < 3

      # Reject if it looks like included items (appliances)
      return false if s.match?(/washer|dryer|dishwasher|refrigerator|stove|microwave|fireplace|satellite|security|hot tub|camera|speaker|TV|generator/i)

      # Reject if it contains checkbox markers
      return false if s.match?(/✘|☒|☐|✓|✔/)

      # Reject if it's just punctuation/underscores
      return false if s.match?(/^[;_\s]+$/)

      # Reject if it contains "Included Items" context
      return false if s.match?(/Included Items|Specific Term.*5/i)

      # Should contain at least one capital letter (brokerage names are capitalized)
      return false unless s.match?(/[A-Z]/)

      true
    end

    def valid_broker_name?(value)
      return false unless value
      s = value.to_s.strip

      # Reject if too short
      return false if s.length < 3

      # Reject if it looks like included items (appliances)
      return false if s.match?(/washer|dryer|dishwasher|refrigerator|stove|microwave|fireplace|satellite|security|hot tub|camera|speaker|TV|generator/i)

      # Reject if it contains checkbox markers
      return false if s.match?(/✘|☒|☐|✓|✔/)

      # Reject if it's just punctuation/underscores
      return false if s.match?(/^[;_\s]+$/)

      # Should look like a name (contains letters, possibly with spaces)
      return false unless s.match?(/[A-Za-z]/)

      true
    end

    def extract_context(match_data, text, window: 100)
      if match_data.is_a?(MatchData)
        start_pos = [ match_data.begin(0) - window, 0 ].max
        end_pos = [ match_data.end(0) + window, text.length ].min
        text[start_pos...end_pos].strip
      else
        # If match_data is a position integer
        start_pos = [ match_data - window, 0 ].max
        end_pos = [ match_data + window, text.length ].min
        text[start_pos...end_pos].strip
      end
    end

    def estimate_page_from_text(text_span)
      # Simple heuristic: if we have page markers, use them
      # Otherwise default to page 1 for Form 21 primary facts
      1
    end
  end
end
