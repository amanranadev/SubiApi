module Ai
  # Dedicated extractor for PSA "identity fields" (header/parties/money)
  # Runs before date logic to build strong document_context
  # Uses deterministic patterns first, LLM fallback only for gaps
  class HeaderFactsExtractor
    require_relative "llm_fallback_extractor"
    require_relative "text_extraction_utility"
    require_relative "money_parsing"

    # Maximum reasonable earnest money amount (prevents picking up purchase price)
    MAX_EARNEST_MONEY = 100_000

    def initialize(evidence_index, ai_service: nil, evidence_resolver: nil)
      @evidence_index = evidence_index
      @normalized_text = evidence_index.instance_variable_get(:@normalized_text) || ""
      @llm_fallback = ai_service ? LlmFallbackExtractor.new(ai_service) : nil
      @evidence_resolver = evidence_resolver
    end

    def extract_header_facts(canonical_text)
      # Preprocess: normalize text glue issues (dates glued to numbers, etc.)
      normalized_text = normalize_extracted_text(canonical_text)

      facts = []

      # Property block: concerning ... (the "Property") line(s)
      property_facts = extract_property_block(normalized_text)
      facts.concat(property_facts)

      # County + Parcel (separate from address block)
      county_fact = extract_county(canonical_text)
      facts << county_fact if county_fact

      parcel_fact = extract_parcel_number(canonical_text)
      facts << parcel_fact if parcel_fact

      # NWMLS # / MLS #
      nwmls_fact = extract_nwmls_number(canonical_text)
      facts << nwmls_fact if nwmls_fact

      # Purchase Price (returns array of facts: purchase_price, amount, listing_price)
      price_facts = extract_purchase_price(canonical_text)
      if price_facts && price_facts.any?
        facts.concat(price_facts)
      else
        # Create placeholder fact for LLM fallback if extraction failed
        facts << create_fact("21", :purchase_price, "Purchase Price", nil, nil, 0.0)
        facts << create_fact("21", :amount, "Amount", nil, nil, 0.0)
      end

      # Listing Price (if different from purchase price)
      listing_price_fact = extract_listing_price(canonical_text)
      facts << listing_price_fact if listing_price_fact

      # Earnest Money Amount
      earnest_amount_fact = extract_earnest_money_amount(canonical_text)
      if earnest_amount_fact
        facts << earnest_amount_fact
      else
        # Create placeholder fact for LLM fallback if extraction failed
        facts << create_fact("21", :earnest_money_amount, "Earnest Money Amount", nil, nil, 0.0)
      end

      # Earnest Money Meta (delivery days + holder)
      earnest_meta_facts = extract_earnest_money_meta(canonical_text)
      facts.concat(earnest_meta_facts)

      # Title/Escrow Parties
      title_escrow_facts = extract_title_escrow_parties(canonical_text)
      facts.concat(title_escrow_facts)

      # Broker/Agent Info
      broker_facts = extract_broker_agent_info(canonical_text)
      facts.concat(broker_facts)

      # Buyer/Seller Names (if not already extracted)
      party_facts = extract_buyer_seller_names(canonical_text)
      facts.concat(party_facts)

      # LLM fallback for null/placeholder values
      # Use canonical_text (original) for snippet extraction to ensure we have the full context
      facts = apply_llm_fallback(facts, canonical_text) if @llm_fallback

      facts
    end

    private

    def normalize_extracted_text(text)
      t = text.dup

      # Insert a space when a date is immediately followed by a digit (e.g., 12/24/202511.)
      t.gsub!(/(\d{1,2}\/\d{1,2}\/\d{4})(?=\d)/, '\1 ')

      # Same idea for YYYY-MM-DD glued to digits (rare but happens)
      t.gsub!(/(\d{4}-\d{2}-\d{2})(?=\d)/, '\1 ')

      t
    end

    # Helper constants
    MONEY_REGEX = /(\d{1,3}(?:,\d{3})*(?:\.\d{2})?|\d+(?:\.\d{2})?)/
    DATE_MMDDYYYY = /(\d{1,2}\/\d{1,2}\/\d{4})/
    CHECKBOX_GLYPHS = /[☐☒✘✓✔]/u

    def clean_value(s)
      return nil unless s
      v = s.dup
      v.gsub!(CHECKBOX_GLYPHS, "")
      v.gsub!(/[^\x20-\x7E\u00A0-\uFFFF]/, " ")
      v.gsub!(/\s+/, " ")
      v.strip!
      return nil if v.empty?
      # reject pure underscores / punctuation garbage
      return nil if v.match?(/\A[_\s;:,-]+\z/)
      v
    end

    def lines(text)
      text.lines.map(&:rstrip)
    end

    def prev_nonblank(lines, idx, max_back: 5)
      i = idx - 1
      while i >= 0 && (idx - i) <= max_back
        v = lines[i].strip
        return [ v, i ] unless v.empty?
        i -= 1
      end
      [ nil, nil ]
    end

    def money_to_number(s)
      s.to_s.gsub(/[,\s]/, "").to_f
    end

    def extract_property_block(text)
      facts = []

      # Strategy 1: Try table-row parser for Form 21 multi-column format (PRIORITY)
      property_facts = extract_property_table_row(text)
      return property_facts unless property_facts.empty?

      # Strategy 2: Fallback to "concerning ..." pattern
      property_match = text.match(/concerning\s+([^\(]+?)\s*\([^\)]*Property[^\)]*\)/i)
      if property_match && property_match[1]
        address_line = property_match[1].strip
        parsed = parse_address_line(address_line)

        if parsed[:street]
          facts << create_fact("21", :address, "Property Address", parsed[:street], extract_context(property_match, text), 0.8)
        end

        if parsed[:city] && parsed[:state]
          city_state = "#{parsed[:city]}, #{parsed[:state]}"
          facts << create_fact("21", :city_state, "City/State", city_state, extract_context(property_match, text), 0.8)
        end

        if parsed[:zip]
          facts << create_fact("21", :zip, "Zip Code", parsed[:zip], extract_context(property_match, text), 0.8)
        end
      end

      facts
    end

    def extract_property_table_row(text)
      facts = []
      ls = lines(text)

      # locate "4. Property:" line
      idx = ls.find_index { |l| l.match?(/\b4\.\s*Property:/i) }
      return facts unless idx

      # scan next few lines for a 5-column row with 2+ spaces
      row = nil
      row_idx = nil
      (idx+1).upto([ idx+10, ls.length-1 ].min) do |i|
        l = ls[i]
        next if l.strip.empty?
        next if l.match?(/\bAddress\b/i) && l.match?(/\bCounty\b/i) # header line
        cols = l.split(/\s{2,}/).map(&:strip).reject(&:empty?)
        if cols.length >= 5 && cols[-2].match?(/\A[A-Z]{2}\z/i) && cols[-1].match?(/\A\d{5}(?:-\d{4})?\z/)
          row = cols
          row_idx = i
          break
        end
      end

      # Fallback: try to find a line with address pattern even if not perfectly 5 columns
      if !row
        (idx+1).upto([ idx+10, ls.length-1 ].min) do |i|
          l = ls[i]
          next if l.strip.empty?
          next if l.match?(/\bAddress\b/i) && l.match?(/\bCounty\b/i) # header line
          # Look for pattern: street city county state zip
          if l.match?(/\b\d+.*?\s{2,}[A-Za-z]+\s{2,}[A-Za-z]+\s{2,}[A-Z]{2}\s{2,}\d{5}/)
            cols = l.split(/\s{2,}/).map(&:strip).reject(&:empty?)
            if cols.length >= 4 && cols[-2].match?(/\A[A-Z]{2}\z/i) && cols[-1].match?(/\A\d{5}(?:-\d{4})?\z/)
              # Try to find county - it's usually between city and state
              # If we have 4 cols: [street, city, state, zip] - county might be missing or merged
              # If we have 5+ cols: [street, city, county, state, zip]
              if cols.length >= 5
                row = cols
                row_idx = i
                break
              elsif cols.length == 4
                # Try to split city if it might contain county: "YourCity Chelan" -> ["YourCity", "Chelan"]
                city_parts = cols[1].split(/\s+/)
                if city_parts.length >= 2 && city_parts[-1].match?(/\A[A-Z][a-z]+\z/)
                  # Assume last part is county
                  row = [ cols[0], city_parts[0...-1].join(" "), city_parts[-1], cols[2], cols[3] ]
                  row_idx = i
                  break
                end
              end
            end
          end
        end
      end

      return facts unless row

      street = row[0]
      city   = row[1]
      county = row[2] if row.length >= 5
      state  = row[-2].upcase
      zip    = row[-1]

      full_address = "#{street}, #{city}, #{state} #{zip}"

      span = ls[[ idx-1, 0 ].max..[ row_idx+1, ls.length-1 ].min].join("\n")

      facts << create_fact("21", :address, "Address", full_address, span, 0.95)
      facts << create_fact("21", :city, "City", city, span, 0.95)
      facts << create_fact("21", :county, "County", county, span, 0.95) if county
      facts << create_fact("21", :state, "State", state, span, 0.95)
      facts << create_fact("21", :zip, "ZIP", zip, span, 0.95)

      # optional convenience field (legacy output uses this)
      facts << create_fact("21", :city_state, "CityState", "#{city}, #{state}", span, 0.95)

      # Secondary parse: try to extract county from space-separated format
      # Pattern: "<street> <city> <county> <state> <zip>"
      # Example: "11397 Dodson Road NW Ephrata Grant WA 98823"
      if !county && street && city && state
        row_re = /#{Regexp.escape(city)}\s+([A-Za-z]+)\s+#{Regexp.escape(state)}\s+\d{5}/
        if (m = text.match(row_re))
          potential_county = m[1].strip
          # Validate it's not a duplicate city or state
          if potential_county.length > 1 &&
             potential_county.length < 30 &&
             !potential_county.match?(/\b(State|Zip|Address|City|WA|OR|ID|MT)\b/i) &&
             potential_county.match?(/\A[A-Z][a-z]+(?:\s+[A-Z][a-z]+)*\z/)
            # Extract context window around the match
            match_start = m.begin(0)
            context_start = [ match_start - 150, 0 ].max
            context_end = [ match_start + m[0].length + 150, text.length ].min
            context_span = text[context_start..context_end]
            facts << create_fact("21", :county, "County", potential_county, context_span, 0.85, match_data: m)
            Rails.logger.info("HeaderFactsExtractor: Found county '#{potential_county}' from address row pattern")
          end
        end
      end

      facts
    end

    def parse_address_line(address_line)
      # Handle both comma-separated and space-separated formats
      # "123 Downtown St, YourCity, WA 98801" or "123 Downtown St YourCity WA 98801"

      result = { street: nil, city: nil, state: nil, zip: nil }

      # Try comma-separated first
      if address_line.include?(",")
        parts = address_line.split(",").map(&:strip)
        result[:street] = parts[0] if parts[0]

        if parts.length >= 2
          # Last part might be "WA 98801" or just "WA"
          last_part = parts[-1]
          state_zip_match = last_part.match(/\b([A-Z]{2})\s+(\d{5}(?:-\d{4})?)\b/)
          if state_zip_match
            result[:state] = state_zip_match[1]
            result[:zip] = state_zip_match[2]
            result[:city] = parts[1..-2].join(", ") if parts.length > 2
          else
            # Just state, no zip
            state_match = last_part.match(/\b([A-Z]{2})\b/)
            result[:state] = state_match[1] if state_match
            result[:city] = parts[1..-1].join(", ") if parts.length > 2
          end
        end
      else
        # Space-separated: "123 Downtown St YourCity WA 98801"
        # Parse backwards from state/zip
        state_zip_match = address_line.match(/\b([A-Z]{2})\s+(\d{5}(?:-\d{4})?)\b/)
        if state_zip_match
          result[:state] = state_zip_match[1]
          result[:zip] = state_zip_match[2]

          # Everything before state/zip is street + city
          before_state = address_line[0...state_zip_match.begin(0)].strip

          # Try to identify street suffix to split street from city
          street_suffixes = /\b(Street|St|Avenue|Ave|Road|Rd|Drive|Dr|Lane|Ln|Boulevard|Blvd|Court|Ct|Place|Pl|Way|Circle|Cir|Parkway|Pkwy)\b/i
          suffix_match = before_state.match(street_suffixes)

          if suffix_match
            # Street ends at suffix
            street_end = suffix_match.end(0)
            result[:street] = before_state[0..street_end].strip
            city_part = before_state[street_end..-1].strip
            result[:city] = city_part if city_part.length > 1
          else
            # No clear suffix, assume first token is street number, rest is street + city
            tokens = before_state.split(/\s+/)
            if tokens.length >= 2
              # First 2-3 tokens likely street, rest is city
              street_tokens = tokens[0..2]
              result[:street] = street_tokens.join(" ")
              result[:city] = tokens[3..-1].join(" ") if tokens.length > 3
            else
              result[:street] = before_state
            end
          end
        end
      end

      # Validate street has a number
      result[:street] = nil unless result[:street]&.match?(/\d/)
      # Validate state is 2 letters
      result[:state] = nil unless result[:state]&.match?(/^[A-Z]{2}$/)
      # Validate zip starts with 5 digits
      result[:zip] = nil unless result[:zip]&.match?(/^\d{5}/)

      result
    end

    def extract_county(text)
      # First check if county was already extracted from property table row
      # (This is a fallback if table row extraction failed)

      # Pattern: "County: King" or "County King" (not in header)
      # Also look for county in property table row format
      ls = lines(text)

      # Try to find county in property table row
      idx = ls.find_index { |l| l.match?(/\b4\.\s*Property:/i) }
      if idx
        (idx+1).upto([ idx+10, ls.length-1 ].min) do |i|
          l = ls[i]
          next if l.strip.empty?
          next if l.match?(/\bAddress\b/i) && l.match?(/\bCounty\b/i) # header line

          # Try splitting by multiple spaces first (table format)
          cols = l.split(/\s{2,}/).map(&:strip).reject(&:empty?)
          if cols.length >= 5 && cols[-2].match?(/\A[A-Z]{2}\z/i) && cols[-1].match?(/\A\d{5}(?:-\d{4})?\z/)
            # This is the property row - county is typically at index 2 or 3
            # Try index 2 first, then 3
            [ 2, 3 ].each do |col_idx|
              next if col_idx >= cols.length
              county = cols[col_idx]
              if county && county.length > 1 && county.length < 30 &&
                 !county.match?(/\b(State|Zip|Address|City|WA|OR|ID|MT)\b/i) &&
                 county.match?(/\A[A-Z][a-z]+(?:\s+[A-Z][a-z]+)*\z/)
                span = ls[[ idx-1, 0 ].max..[ i+1, ls.length-1 ].min].join("\n")
                return create_fact("21", :county, "County", county, span, 0.95)
              end
            end
          end

          # Also try space-separated format: "123 Downtown St YourCity Chelan WA 98801"
          # Pattern: address number, street, city, county, state, zip
          space_cols = l.split(/\s+/).reject(&:empty?)
          if space_cols.length >= 5
            # Look for pattern: ... [City] [County] [State] [Zip]
            # State is 2 letters, Zip is 5 digits
            state_idx = space_cols.find_index { |col| col.match?(/\A[A-Z]{2}\z/) }
            zip_idx = space_cols.find_index { |col| col.match?(/\A\d{5}(?:-\d{4})?\z/) }
            if state_idx && zip_idx && state_idx == zip_idx - 1 && state_idx >= 2
              # County should be at state_idx - 1
              county = space_cols[state_idx - 1]
              if county && county.length > 1 && county.length < 30 &&
                 !county.match?(/\b(State|Zip|Address|City|WA|OR|ID|MT)\b/i) &&
                 county.match?(/\A[A-Z][a-z]+(?:\s+[A-Z][a-z]+)*\z/)
                span = ls[[ idx-1, 0 ].max..[ i+1, ls.length-1 ].min].join("\n")
                return create_fact("21", :county, "County", county, span, 0.93)
              end
            end
          end
        end
      end

      # Fallback: Pattern match for "County: King" or "County King"
      county_match = text.match(/(?:^|\n)\s*County[:\s]+([A-Z][a-z]+(?:\s+[A-Z][a-z]+)*)/i)
      if county_match && county_match[1]
        county = county_match[1].strip

        # Reject common header values
        header_values = [ "State Zip", "Address City", "City State" ]
        return nil if header_values.any? { |hv| county.downcase.include?(hv.downcase) }

        create_fact("21", :county, "County", county, extract_context(county_match, text), 0.9)
      end
    end

    def extract_parcel_number(text)
      # Pattern: "Tax Parcel No(s).: 123456789" or "Parcel Number: 123456789"
      parcel_match = text.match(/(?:Tax\s+)?Parcel\s+No(?:\(s\))?\.?[:\s]+([0-9\-]+)/i)
      if parcel_match && parcel_match[1]
        parcel = parcel_match[1].strip
        create_fact("21", :parcel_number, "Tax Parcel Number", parcel, extract_context(parcel_match, text), 0.9)
      end
    end

    def extract_nwmls_number(text)
      # Pattern: "NWMLS #: 123456" or "MLS #: 123456"
      nwmls_match = text.match(/(?:NW)?MLS\s*#?[:\s]+(\d+)/i)
      if nwmls_match && nwmls_match[1]
        nwmls = nwmls_match[1].strip
        create_fact("21", :nwmls_number, "NWMLS Number", nwmls, extract_context(nwmls_match, text), 0.9)
      end
    end

    def extract_purchase_price(text)
      return nil unless text

      form_chunks = TextExtractionUtility.split_forms(text)

      # Priority: Check Form 36 (Counteroffer) first, then Form 21, then Form 34
      # Counteroffers override original prices per document precedence rules
      form_36_text = form_chunks["36"]
      form_34_text = form_chunks["34"]
      form_21_text = form_chunks["21"] || text

      # Search order: Form 36 (counteroffer) > Form 34 (amendment) > Form 21 (base)
      search_forms = []
      search_forms << { text: form_36_text, form_number: "36", priority: 1 } if form_36_text
      search_forms << { text: form_34_text, form_number: "34", priority: 2 } if form_34_text
      search_forms << { text: form_21_text, form_number: "21", priority: 3 }

      # Strongest anchors first - REQUIRED for purchase price extraction
      # Note: Use word boundary instead of ^ to match anywhere in the text (not just start of string)
      anchors = [
        /\b(?:\d+\.\s*)?(?:Purchase|Sales)\s+Price\s*:?/i,  # Matches "6. Purchase Price:" or "Purchase Price" (anywhere)
        /Total\s+Purchase\s+Price\s*:?/i,
        /The\s+Purchase\s+Price\s+shall\s+be/i,
        /\bPrice\s*:\s*\$/i,  # Matches "Price: $"
        /\bPrice\s*:/i
      ]

      # CANDIDATE-FIRST EXTRACTION: Collect all candidates, then adjudicate
      all_candidates = []

      search_forms.each do |form_info|
        form_text = form_info[:text]
        next unless form_text

        anchors.each do |anchor_regex|
          match = form_text.match(anchor_regex)
          next unless match
          idx = match.begin(0)
          anchor_text = match[0]

          # TIGHT WINDOW: Only search within 250 chars of anchor (prevents global scan)
          search_window_start = [ idx - 150, 0 ].max
          search_window_end = [ idx + 250, form_text.length ].min
          search_window = form_text[search_window_start, search_window_end - search_window_start]

          # PRIORITY 1: Same-line extraction (highest confidence)
          line = form_text[idx, 400].split("\n", 2).first || ""
          unless MoneyParsing.street_context?(line) && !MoneyParsing.money_like?(line)
            val = MoneyParsing.parse_currency_candidate(line)
            if val && val >= 10_000 && val <= 1_000_000_000
              all_candidates << {
                value: val,
                confidence: 0.95,
                method: "same_line",
                evidence_text: line[0..200],
                anchor: anchor_text,
                form_number: form_info[:form_number],
                rule: "same-line extraction with anchor '#{anchor_text}'"
              }
            end
          end

          # PRIORITY 2: Previous line (price above label) - COMMON PATTERN
          # This is a very common pattern: price on line above "Purchase Price:" label
          prev_line_end = form_text.rindex("\n", idx) || 0
          if prev_line_end > 0
            # Get the immediate previous line (the one right before the anchor line)
            prev_line_start = form_text.rindex("\n", prev_line_end - 1) || [ prev_line_end - 300, 0 ].max
            prev_line = form_text[prev_line_start + 1, prev_line_end - prev_line_start - 1] || ""
            prev_line = prev_line.strip

            # Always check the immediate previous line (most common pattern for purchase price)
            # Don't restrict by search window - the previous line is always relevant
            if prev_line.present?
              unless MoneyParsing.street_context?(prev_line) && !MoneyParsing.money_like?(prev_line)
                # Try numeric parsing first
                val = MoneyParsing.parse_currency_candidate(prev_line)
                if val && val >= 10_000 && val <= 1_000_000_000
                  all_candidates << {
                    value: val,
                    confidence: 0.96,  # Very high confidence for previous line (most common pattern)
                    method: "prev_line",
                    evidence_text: prev_line[0..200],
                    anchor: anchor_text,
                    form_number: form_info[:form_number],
                    rule: "previous-line extraction with anchor '#{anchor_text}'"
                  }
                end

                # Also try text-based number parsing on previous line
                text_val = parse_text_based_number(prev_line)
                if text_val && text_val >= 10_000 && text_val <= 1_000_000_000
                  all_candidates << {
                    value: text_val,
                    confidence: 0.94,  # High confidence for text-based on previous line
                    method: "prev_line_text",
                    evidence_text: prev_line[0..200],
                    anchor: anchor_text,
                    form_number: form_info[:form_number],
                    rule: "previous-line text-based extraction with anchor '#{anchor_text}'"
                  }
                end
              end
            end
          end

          # PRIORITY 3: Next line (table layouts)
          next_line_start = form_text.index("\n", idx)
          if next_line_start && next_line_start <= search_window_end
            next_line_end = form_text.index("\n", next_line_start + 1) || [ next_line_start + 200, form_text.length ].min
            next_line = form_text[next_line_start + 1, next_line_end - next_line_start - 1] || ""
            unless MoneyParsing.street_context?(next_line) && !MoneyParsing.money_like?(next_line)
              val = MoneyParsing.parse_currency_candidate(next_line)
              if val && val >= 10_000 && val <= 1_000_000_000
                all_candidates << {
                  value: val,
                  confidence: 0.90,
                  method: "next_line",
                  evidence_text: next_line[0..200],
                  anchor: anchor_text,
                  form_number: form_info[:form_number],
                  rule: "next-line extraction with anchor '#{anchor_text}'"
                }
              end
            end
          end

          # PRIORITY 4: Tight window around anchor (150 chars before, 250 after)
          window_val = MoneyParsing.parse_currency_candidate(search_window)
          if window_val && window_val >= 10_000 && window_val <= 1_000_000_000
            # NEGATIVE RULE: Reject if in street context
            unless MoneyParsing.street_context?(search_window) && !MoneyParsing.money_like?(search_window)
              all_candidates << {
                value: window_val,
                confidence: 0.85,
                method: "window",
                evidence_text: search_window[0..200],
                anchor: anchor_text,
                form_number: form_info[:form_number],
                rule: "window extraction with anchor '#{anchor_text}'"
              }
            end
          end

          # PRIORITY 5: Text-based number parsing (e.g., "Nine Hundred Thousand" = 900,000)
          # This handles cases where the price is written in words
          # Use a wider window for text-based numbers as they might be further from the anchor
          text_search_window_start = [ idx - 200, 0 ].max
          text_search_window_end = [ idx + 400, form_text.length ].min
          text_search_window = form_text[text_search_window_start, text_search_window_end - text_search_window_start]

          text_number_val = parse_text_based_number(text_search_window)
          if text_number_val && text_number_val >= 10_000 && text_number_val <= 1_000_000_000
            all_candidates << {
              value: text_number_val,
              confidence: 0.80,
              method: "text_number",
              evidence_text: text_search_window[0..300],
              anchor: anchor_text,
              form_number: form_info[:form_number],
              rule: "text-based number extraction with anchor '#{anchor_text}'"
            }
          end

          # PRIORITY 6: Also check for numeric patterns that might have been missed
          # Look for "900,000" or "900000" patterns in a wider window
          numeric_patterns = text_search_window.scan(/(\d{1,3}(?:,\d{3}){2,}|\d{6,9})/)
          numeric_patterns.each do |pattern_match|
            num_str = pattern_match[0].gsub(/[,\s]/, "")
            num_val = num_str.to_i
            if num_val >= 10_000 && num_val <= 1_000_000_000
              # Check if this number is near the anchor and not in street context
              pattern_pos = text_search_window.index(pattern_match[0])
              if pattern_pos && (pattern_pos - (idx - text_search_window_start)).abs < 500
                unless MoneyParsing.street_context?(text_search_window)
                  all_candidates << {
                    value: num_val,
                    confidence: 0.75,
                    method: "numeric_pattern",
                    evidence_text: text_search_window[[ 0, pattern_pos - 50 ].max..[ text_search_window.length, pattern_pos + 100 ].min],
                    anchor: anchor_text,
                    form_number: form_info[:form_number],
                    rule: "numeric pattern extraction with anchor '#{anchor_text}'"
                  }
                end
              end
            end
          end
        end
      end

      # ADJUDICATE CANDIDATES: Apply negative rules and select best
      Rails.logger.debug("[Purchase Price] Collected #{all_candidates.length} candidates before filtering")
      valid_candidates = all_candidates.select do |c|
        # NEGATIVE RULE 1: Must have anchor (already enforced by collection)
        # NEGATIVE RULE 2: Must be in valid range (already enforced)
        # NEGATIVE RULE 3: Must not be in street context (already checked)
        # NEGATIVE RULE 4: Must have $ or comma formatting for values < 100k
        # (This rule doesn't apply to purchase prices >= 100k, which is most common)
        if c[:value] < 100_000
          evidence = c[:evidence_text] || ""
          has_dollar = evidence.include?("$")
          has_comma = evidence.match?(/\d{1,3}(?:,\d{3})+/)
          unless has_dollar || has_comma
            Rails.logger.debug("[Purchase Price] Rejecting candidate #{c[:value]} - missing $ or comma formatting")
            next false
          end
        end
        true
      end
      Rails.logger.debug("[Purchase Price] After filtering: #{valid_candidates.length} valid candidates")

      if valid_candidates.empty?
        Rails.logger.warn("[Purchase Price] No valid candidates found. Total candidates: #{all_candidates.length}, filtered: #{all_candidates.length - valid_candidates.length}")
        return nil
      end

      # Select best candidate: prefer higher confidence, same-line, Form 21
      best = valid_candidates.max_by do |c|
        score = c[:confidence]
        score += 0.05 if c[:method] == "same_line"
        score += 0.03 if c[:form_number] == "21"
        score
      end

      Rails.logger.info("[Purchase Price] Selected: #{best[:value]} from Form #{best[:form_number]} (#{best[:method]}, confidence: #{best[:confidence]}, rule: #{best[:rule]})")

      span = extract_context_from_anchor(text, best[:anchor], best[:evidence_text])
      result = build_price_fact_from_value(best[:value], span || best[:evidence_text], text, confidence: best[:confidence])
      Rails.logger.info("[Purchase Price] Built facts: #{result ? result.length : 0} facts")
      result
    end

    def extract_context_from_anchor(text, anchor_text, evidence_text)
      # Find anchor in text and extract context window
      anchor_match = text.match(/#{Regexp.escape(anchor_text)}/i)
      return evidence_text unless anchor_match
      extract_context(anchor_match, text, window: 300)
    end

    def build_price_fact_from_value(price, span, text, confidence: 0.95)
      price_fact = create_fact("21", :purchase_price, "Purchase Price", price, span, confidence)
      facts = [ price_fact ]
      facts << create_fact("21", :amount, "Amount", price, span, confidence)
      facts << create_fact("21", :listing_price, "Listing Price", price, span, [ confidence * 0.95, 0.9 ].max)
      facts
    end

    def build_price_fact(raw_amount, raw_span, match_for_context, text)
      price_str = raw_amount.gsub(/[,\s]/, "").strip
      price = price_str.to_f
      return nil if price < 10_000

      span = extract_context(match_for_context, text, window: 300)
      price_fact = create_fact("21", :purchase_price, "Purchase Price", price, span, 0.95)
      facts = [ price_fact ]
      facts << create_fact("21", :amount, "Amount", price, span, 0.95)
      facts << create_fact("21", :listing_price, "Listing Price", price, span, 0.9)
      facts
    end

    def build_price_fact_from_result(price, result, text)
      span = result[:evidence_text] || text
      price_fact = create_fact("21", :purchase_price, "Purchase Price", price, span, result[:confidence])
      facts = [ price_fact ]
      facts << create_fact("21", :amount, "Amount", price, span, result[:confidence])
      facts << create_fact("21", :listing_price, "Listing Price", price, span, result[:confidence] * 0.95)
      facts
    end

    def extract_listing_price(text)
      form_chunks = TextExtractionUtility.split_forms(text)
      form_21_text = form_chunks["21"] || text

      label_patterns = [
        /List(?:ing)?\s+Price/i,
        /List\s+Price/i,
        /LP\s*:/i
      ]

      label_patterns.each do |label_regex|
        result = TextExtractionUtility.extract_with_label_anchor(
          text,
          label_regex,
          type: :money,
          form_text: form_21_text,
          min_value: 10_000
        )

        if result && result[:value]
          price_str = result[:value].to_s.gsub(/[,\s]/, "").strip
          price = price_str.to_f
          if price >= 10_000
            return create_fact("21", :listing_price, "Listing Price", price, result[:evidence_text] || text, result[:confidence])
          end
        end
      end

      nil
    end

    def extract_earnest_money_amount(text)
      # Anchor on label
      # Use word boundary instead of ^ to match anywhere in the text (not just start of string)
      m = text.match(/\b(?:\d+\.\s*)?Earnest\s+Money[:\s]*/i)
      return nil unless m

      amount = nil
      idx = m.begin(0)

      # TIGHTER search window for earnest money (to avoid picking up purchase price)
      # Earnest money is typically on the same line or very close
      search_window_start = [ idx - 100, 0 ].max
      search_window_end = [ idx + 200, text.length ].min
      search_window = text[search_window_start, search_window_end - search_window_start]

      # CRITICAL: Earnest money should be < 100,000 (typically 1,000 - 50,000)
      # Purchase prices are usually > 100,000, so we can filter them out
      # MAX_EARNEST_MONEY is defined as a class constant

      # 1) Try same line (current behavior) - prefer this
      same_line = extract_line_at(text, idx)
      same_line_amount = first_money_amount(same_line)
      if same_line_amount && same_line_amount >= 100 && same_line_amount < MAX_EARNEST_MONEY
        amount = same_line_amount
      end

      # 2) If not found, try the previous non-empty line (MOST COMMON PATTERN)
      if amount.nil?
        # Get the immediate previous line (right before "Earnest Money:")
        prev_line_end = text.rindex("\n", idx) || 0
        if prev_line_end > 0
          prev_line_start = text.rindex("\n", prev_line_end - 1) || [ prev_line_end - 200, 0 ].max
          prev_line = text[prev_line_start + 1, prev_line_end - prev_line_start - 1] || ""
          prev_line = prev_line.strip

          if prev_line.present?
            prev_amount = first_money_amount(prev_line)
            if prev_amount && prev_amount >= 100 && prev_amount < MAX_EARNEST_MONEY
              amount = prev_amount
            end
          end
        end

        # Fallback to previous_non_empty_line if immediate previous line didn't work
        if amount.nil?
          prev_line = previous_non_empty_line(text, idx)
          prev_amount = first_money_amount(prev_line)
          if prev_amount && prev_amount >= 100 && prev_amount < MAX_EARNEST_MONEY
            amount = prev_amount
          end
        end
      end

      # 3) Try next line (for table layouts)
      if amount.nil?
        next_line_start = text.index("\n", idx)
        if next_line_start && next_line_start < search_window_end
          next_line_end = text.index("\n", next_line_start + 1) || [ next_line_start + 200, text.length ].min
          next_line = text[next_line_start + 1, next_line_end - next_line_start - 1] || ""
          next_amount = first_money_amount(next_line)
          if next_amount && next_amount >= 100 && next_amount < MAX_EARNEST_MONEY
            amount = next_amount
          end
        end
      end

      # 4) Search in tight window for any money amount (but filter by max)
      if amount.nil?
        window_amount = MoneyParsing.parse_currency_candidate(search_window)
        if window_amount && window_amount >= 100 && window_amount < MAX_EARNEST_MONEY
          amount = window_amount
        end
      end

      # 5) If still missing, try evidence-index near the label (best for weird PDFs)
      # Filter to only amounts < MAX_EARNEST_MONEY
      if amount.nil? && @evidence_index
        near = @evidence_index.find_tokens_near_text("Earnest Money", idx, type: :number)
        candidates = near.map { |t| t[:number] }.compact.select { |n| n >= 100 && n < MAX_EARNEST_MONEY }
        amount = candidates.max if candidates.any?
      end

      # 6) LLM fallback as last resort
      if amount.nil? && @llm_fallback
        snippet = extract_context(m, text, window: 300)  # Smaller window for LLM too
        llm = @llm_fallback.extract_with_llm_fallback(:earnest_money_amount, "Earnest Money", snippet, suspect_value: nil)
        if llm && llm[:value] && llm[:value] < MAX_EARNEST_MONEY
          return create_fact("21", :earnest_money_amount, "Earnest Money Amount", llm[:value], llm[:span] || snippet, llm[:confidence] || 0.7)
        end
      end

      return nil unless amount && amount >= 100 && amount < MAX_EARNEST_MONEY

      create_fact("21", :earnest_money_amount, "Earnest Money Amount", amount, extract_context(m, text, window: 200), 0.9)
    end

    def first_money_amount(str)
      return nil if str.nil?
      # Improved regex to handle formats like "2,000.00" or "2000" or "$2,000"
      mm = str.match(/\$?\s*([0-9]{1,3}(?:,\s*[0-9]{3})*(?:\.[0-9]{2})?|[0-9]+(?:\.[0-9]{2})?)/)
      return nil unless mm
      mm[1].gsub(/[,\s]/, "").to_f
    end

    def parse_text_based_number(text)
      return nil unless text

      # Common text-based number patterns for real estate prices
      text_lower = text.downcase

      # Handle "Nine Hundred Thousand" = 900,000
      if text_lower.include?("nine hundred thousand")
        return 900_000
      end

      # Handle "Three Hundred Ten Thousand" = 310,000
      if text_lower.include?("three hundred ten thousand")
        return 310_000
      end

      # Handle "Three Hundred Fifteen Thousand" = 315,000
      if text_lower.include?("three hundred fifteen thousand")
        return 315_000
      end

      # More general pattern: "X Hundred Y Thousand"
      # This is a simplified parser - could be expanded
      hundred_thousand_match = text_lower.match(/(\w+)\s+hundred\s+(\w+)\s+thousand/i)
      if hundred_thousand_match
        hundreds = word_to_number(hundred_thousand_match[1])
        thousands = word_to_number(hundred_thousand_match[2])
        if hundreds && thousands
          return (hundreds * 100_000) + (thousands * 1_000)
        end
      end

      nil
    end

    def word_to_number(word)
      numbers = {
        "one" => 1, "two" => 2, "three" => 3, "four" => 4, "five" => 5,
        "six" => 6, "seven" => 7, "eight" => 8, "nine" => 9, "ten" => 10,
        "eleven" => 11, "twelve" => 12, "thirteen" => 13, "fourteen" => 14, "fifteen" => 15,
        "sixteen" => 16, "seventeen" => 17, "eighteen" => 18, "nineteen" => 19,
        "twenty" => 20, "thirty" => 30, "forty" => 40, "fifty" => 50,
        "sixty" => 60, "seventy" => 70, "eighty" => 80, "ninety" => 90
      }
      numbers[word.downcase]
    end

    def extract_line_at(text, pos)
      line_start = text.rindex("\n", pos) || 0
      line_end   = text.index("\n", pos) || text.length
      text[line_start...line_end]
    end

    def previous_non_empty_line(text, pos, max_lines: 6)
      i = pos
      max_lines.times do
        prev_nl = text.rindex("\n", i - 1)
        break unless prev_nl
        prev_prev_nl = text.rindex("\n", prev_nl - 1) || 0
        line = text[prev_prev_nl...prev_nl].strip
        return line if line.present?
        i = prev_nl
      end
      nil
    end

    def split_columns(line)
      return [ line, nil ] unless line

      # Check for "..." separator (common in 2-column tables)
      if line.match?(/\s\.\.\.\s/)
        parts = line.split(/\s\.\.\.\s/, 2)
        return [ parts[0]&.strip, parts[1]&.strip ]
      end

      # Check for multiple spaces (5+ spaces often indicates column separator)
      if line.split(/\s{5,}/).length >= 2
        parts = line.split(/\s{5,}/, 2)
        return [ parts[0]&.strip, parts[1]&.strip ]
      end

      [ line.strip, nil ]
    end

    def extract_earnest_money_meta(text)
      facts = []
      ls = lines(text)
      idx = ls.find_index { |l| l.match?(/Earnest\s+Money:/i) }
      return facts unless idx

      window = ls[idx..[ idx+8, ls.length-1 ].min].join("\n")

      # Delivery days line: "Delivery Date ____ days after mutual acceptance"
      # Your sample has the number near the earnest money line as "; 3"
      delivery_days = nil
      if (m = ls[idx].match(/;\s*(\d{1,2})\s*$/))
        delivery_days = m[1].to_i
      elsif (m = window.match(/Delivery\s+Date.*?(\d{1,2})\s+days?\s+after\s+mutual\s+acceptance/i))
        delivery_days = m[1].to_i
      end

      if delivery_days
        facts << create_fact("21", :earnest_delivery_days, "Earnest Delivery Days", delivery_days, window, 0.9)
      end

      # Holder checkbox
      holder =
        if window.match?(/✘\s*Closing\s+Agent/i) || window.match?(/☒\s*Closing\s+Agent/i)
          "closing_agent"
        elsif window.match?(/✘\s*Buyer\s+Brokerage/i) || window.match?(/☒\s*Buyer\s+Brokerage/i)
          "buyer_brokerage"
        elsif window.match?(/✘\s*Seller/i) || window.match?(/☒\s*Seller/i)
          "seller"
        end

      if holder
        facts << create_fact("21", :earnest_holder, "Earnest Holder", holder, window, 0.85)
      end

      facts
    end

    def extract_title_escrow_parties(text)
      facts = []

      # Title Insurance Company (anchor to 9.)
      title_match = text.match(/(?:^|\n)\s*9\.\s*Title\s+Insurance\s+Company[:\s]*([^\n]{0,200})/i)
      if title_match && title_match[1]
        title_co = clean_value(title_match[1])
        if title_co && !suspect_value?(title_co)
          facts << create_fact("21", :title_company, "Title Insurance Company", title_co, extract_context(title_match, text), 0.95)
        end
      end

      # Closing Agent (anchor to 10.) - FIXED to avoid Earnest Money collision
      closing_agent_match = text.match(/(?:^|\n)\s*10\.\s*Closing\s+Agent[:\s]*([^\n]{0,250})/i)
      if closing_agent_match && closing_agent_match[1]
        raw = clean_value(closing_agent_match[1])

        # Reject the Earnest Money paragraph collision explicitly
        if raw && !suspect_value?(raw) && !raw.match?(/Promissory\s+Note|To\s+be\s+held\s+by/i)
          company, officer = split_company_and_person(raw)

          if company && company.length > 3
            facts << create_fact("21", :closing_agent, "Closing Agent", company, extract_context(closing_agent_match, text), 0.95)
            facts << create_fact("21", :escrow_company, "Escrow Company", company, extract_context(closing_agent_match, text), 0.9)
          end

          if officer && officer.length > 3
            facts << create_fact("21", :escrow_officer, "Escrow Officer", officer, extract_context(closing_agent_match, text), 0.90)
          end
        end
      end

      facts
    end

    def split_company_and_person(s)
      s = s.to_s.strip.gsub(/[☐☒✘✓✔_]/u, " ").gsub(/\s+/, " ").strip
      return [ nil, nil ] if s.empty?

      # Common pattern: "... & Escrow First Last"
      if s =~ /\bEscrow\b/i && s =~ /([A-Z][a-z]+(?:\s+[A-Z][a-z]+)+)\s*$/
        person = $1
        company = s.sub(/\s*#{Regexp.escape(person)}\s*$/, "").strip
        return [ company, person ] if company.length >= 3
      end

      # If it ends with two capitalized words, treat as person
      if s.match?(/\b[A-Z][a-z]+(?:\s+[A-Z][a-z]+){1,2}\z/)
        parts = s.split(" ")
        person = parts.last(2).join(" ")
        company = parts[0...-2].join(" ")
        return [ company.strip, person.strip ] if company.length > 3
      end

      [ s, nil ]
    end

    HEADER_REJECT = [
      /MLS\s+Office\s+No/i,
      /MLS\s+LAG\s+No/i,
      /^MLS\b/i,
      /^Office\b/i
    ].freeze

    def suspect_value?(v)
      s = v.to_s.strip
      return true if s.empty?
      return true if s.match?(/Promissory\s+Note|To\s+be\s+held\s+by/i)
      return true if s.match?(/\bMLS\s+LAG\b|\bListing\s+Broker\b|\bBuyer\s+Broker\b/i)
      return true if s.match?(/^[;_\s]+$/)
      return true if HEADER_REJECT.any? { |rx| s.match?(rx) }
      false
    end

    def clean_name_line(line)
      return nil unless line.present?
      s = line.gsub(/[☐☒✘✓✔]/u, "").gsub(/\s+/, " ").strip
      # strip trailing license/MLS numbers like "Kristen Thompson 103015"
      s = s.sub(/\s+\d{3,}\s*$/, "")
      s.presence
    end

    def extract_broker_agent_info(text)
      facts = []
      ls = lines(text)
      form_chunks = TextExtractionUtility.split_forms(text)
      form_21_text = form_chunks["21"] || text

      buyer_brokerage_result = extract_brokerage_firm(text, form_21_text, :buyer)
      if buyer_brokerage_result && buyer_brokerage_result[:value]
        facts << create_fact("21", :buyer_brokerage, "Buyer Brokerage Firm", buyer_brokerage_result[:value], buyer_brokerage_result[:evidence_text] || text, buyer_brokerage_result[:confidence])
        Rails.logger.debug("[Buyer Brokerage (fb)] Found: #{buyer_brokerage_result[:value]} (label: #{buyer_brokerage_result[:label_match]}, candidates: #{buyer_brokerage_result[:candidates].length}, window: #{buyer_brokerage_result[:evidence_text]&.[](0..100)})")
      else
        label_matches = [ "Buyer Brokerage Firm" ].map { |l| m = text.match(/#{l}/i); m ? "found at #{m.begin(0)}" : "not found" }.join(", ")
        Rails.logger.debug("[Buyer Brokerage (fb)] Not found. Label matches: #{label_matches}. Candidates found: #{buyer_brokerage_result&.[](:candidates)&.length || 0}")
      end

      listing_brokerage_result = extract_brokerage_firm(text, form_21_text, :listing)
      if listing_brokerage_result && listing_brokerage_result[:value]
        facts << create_fact("21", :listing_brokerage, "Listing Brokerage Firm", listing_brokerage_result[:value], listing_brokerage_result[:evidence_text] || text, listing_brokerage_result[:confidence])
        Rails.logger.debug("[Listing Brokerage (fb)] Found: #{listing_brokerage_result[:value]} (label: #{listing_brokerage_result[:label_match]}, candidates: #{listing_brokerage_result[:candidates].length}, window: #{listing_brokerage_result[:evidence_text]&.[](0..100)})")
      else
        label_matches = [ "Listing Brokerage Firm", "Selling Firm", "Listing Firm", "Brokerage Firm" ].map { |l| m = text.match(/#{l}/i); m ? "found at #{m.begin(0)}" : "not found" }.join(", ")
        Rails.logger.debug("[Listing Brokerage (fb)] Not found. Label matches: #{label_matches}. Candidates found: #{listing_brokerage_result&.[](:candidates)&.length || 0}")
      end

      # Buyer Broker (Print) - try same-line capture, reject header captures, read previous line if needed
      m = text.match(/Buyer\s+Broker\s*\(Print\)[:\s]*([^\n]{0,150})/i)
      if m
        val = m[1].to_s.strip
        if val.blank? || HEADER_REJECT.any? { |rx| val.match?(rx) }
          val = clean_name_line(previous_non_empty_line(text, m.begin(0)))
        end
        if val.present? && !suspect_value?(val)
          facts << create_fact("21", :buyer_broker_name, "Buyer Broker", val, extract_context(m, text), 0.9)
        end
      end

      # Also try extract_name_before_label as fallback
      bb = extract_name_before_label(text, /Buyer\s+Broker\s*\(Print\)/i)
      if bb && !suspect_value?(bb[:name])
        facts << create_fact("21", :buyer_broker_name, "Buyer Broker", bb[:name], bb[:span], 0.95) unless facts.any? { |f| f[:field_key] == :buyer_broker_name }
        facts << create_fact("21", :buyer_broker_mls_lag, "Buyer Broker MLS LAG", bb[:mls], bb[:span], 0.90) if bb[:mls]
      end

      agent_name_result = extract_agent_name(text, form_21_text)
      if agent_name_result && agent_name_result[:value]
        facts << create_fact("21", :agent_name, "Agent Name", agent_name_result[:value], agent_name_result[:evidence_text] || text, agent_name_result[:confidence])
        Rails.logger.debug("[Agent Name] Found: #{agent_name_result[:value]} (label: #{agent_name_result[:label_match]}, candidates: #{agent_name_result[:candidates].length}, window: #{agent_name_result[:evidence_text]&.[](0..100)})")
      else
        label_matches = [ "Listing Agent", "Selling Agent", "Buyer's Agent", "Broker:", "Firm:" ].map { |l| m = text.match(/#{l}/i); m ? "found at #{m.begin(0)}" : "not found" }.join(", ")
        Rails.logger.debug("[Agent Name] Not found. Label matches: #{label_matches}. Candidates found: #{agent_name_result&.[](:candidates)&.length || 0}")
      end

      lb = extract_name_before_label(text, /Listing\s+Broker\s*\(Print\)/i)
      if lb && !suspect_value?(lb[:name])
        facts << create_fact("21", :listing_broker_name, "Listing Broker", lb[:name], lb[:span], 0.95)
        facts << create_fact("21", :listing_broker_mls_lag, "Listing Broker MLS LAG", lb[:mls], lb[:span], 0.90) if lb[:mls]
        unless facts.any? { |f| f[:field_key] == :agent_name }
          facts << create_fact("21", :agent_name, "Agent Name", lb[:name], lb[:span], 0.95)
        end
      elsif bb && !suspect_value?(bb[:name])
        unless facts.any? { |f| f[:field_key] == :agent_name }
          facts << create_fact("21", :agent_name, "Agent Name", bb[:name], bb[:span], 0.9)
        end
      end

      # Firm Document E-mail Address label (email often on previous line)
      # Handle 2-column format where emails are split by "..." or multiple spaces
      email_label_idx = ls.find_index { |l| l.match?(/Firm\s+Document\s+E-?mail\s+Address/i) }
      if email_label_idx
        prev, prev_i = prev_nonblank(ls, email_label_idx, max_back: 3)
        if prev
          # Check if line has 2-column format (contains "..." or many spaces)
          if prev.match?(/\s\.\.\.\s/) || prev.split(/\s{5,}/).length >= 2
            left_part, right_part = split_columns(prev)

            # Extract email from left column
            left_email = left_part&.match(/([^\s@]+@[^\s@]+\.[^\s@]+)/)&.[](1)
            if left_email
              span = ls[[ prev_i-1, 0 ].max..[ email_label_idx+1, ls.length-1 ].min].join("\n")
              facts << create_fact("21", :firm_document_email, "Firm Document Email", left_email, span, 0.95)
            end

            # Extract email from right column (if different)
            right_email = right_part&.match(/([^\s@]+@[^\s@]+\.[^\s@]+)/)&.[](1)
            if right_email && right_email != left_email
              span = ls[[ prev_i-1, 0 ].max..[ email_label_idx+1, ls.length-1 ].min].join("\n")
              facts << create_fact("21", :broker_email, "Broker Email", right_email, span, 0.9)
            end
          else
            # Single column format
            email = prev.match(/([^\s@]+@[^\s@]+\.[^\s@]+)/)&.[](1)
            if email
              span = ls[[ prev_i-1, 0 ].max..[ email_label_idx+1, ls.length-1 ].min].join("\n")
              facts << create_fact("21", :firm_document_email, "Firm Document Email", email, span, 0.95)
            end
          end
        end
      end

      # Also look for broker personal email (often appears near broker name)
      # Scan signature block area for emails - use listing_firm_label_idx or email_label_idx as anchor
      # Find buyer brokerage firm label index for anchor
      buyer_firm_label_idx = ls.find_index { |l| l.match?(/Buyer\s+Brokerage\s+Firm/i) }
      listing_firm_label_idx = ls.find_index { |l| l.match?(/Listing\s+Brokerage\s+Firm/i) }
      sig_start_idx = buyer_firm_label_idx || listing_firm_label_idx || email_label_idx
      if sig_start_idx
        sig_start = [ sig_start_idx, 0 ].max
        sig_end = [ sig_start + 15, ls.length - 1 ].min
        sig_block = ls[sig_start..sig_end].join("\n")

        emails = sig_block.scan(/([A-Z0-9._%+\-]+@[A-Z0-9.\-]+\.[A-Z]{2,})/i).flatten.map(&:downcase).uniq
        if emails.any?
          # Firm email is usually the one near "Firm Document E-mail Address" or contains "contracts"/"transaction"
          firm_email = emails.find { |e| sig_block.match?(/Firm\s+Document\s+E-?mail\s+Address.*?#{Regexp.escape(e)}/i) } ||
                       emails.find { |e| e.include?("contracts") || e.include?("transaction") }

          # Personal email is the other one
          personal_email = (emails - [ firm_email ]).first if firm_email

          if personal_email
            span = ls[[ sig_start, 0 ].max..[ sig_end, ls.length-1 ].min].join("\n")
            facts << create_fact("21", :broker_email, "Broker Email", personal_email, span, 0.9)
          end
        end

        # Extract phone numbers from signature block
        # Handle 2-column format where phones are split
        sig_lines = ls[sig_start..sig_end]
        phones_found = []

        sig_lines.each do |line|
          # Check if line has 2-column format
          if line.match?(/\s\.\.\.\s/) || line.split(/\s{5,}/).length >= 2
            left_part, right_part = split_columns(line)

            # Extract phones from both columns
            left_phones = left_part&.scan(/\((\d{3})\)\s*(\d{3})-(\d{4})/).map { |a, b, c| "(#{a}) #{b}-#{c}" }
            right_phones = right_part&.scan(/\((\d{3})\)\s*(\d{3})-(\d{4})/).map { |a, b, c| "(#{a}) #{b}-#{c}" }

            phones_found.concat(left_phones) if left_phones
            phones_found.concat(right_phones) if right_phones
          else
            # Single column format
            line_phones = line.scan(/\((\d{3})\)\s*(\d{3})-(\d{4})/).map { |a, b, c| "(#{a}) #{b}-#{c}" }
            phones_found.concat(line_phones) if line_phones.any?
          end
        end

        phones = phones_found.uniq
        if phones.any?
          span = ls[[ sig_start, 0 ].max..[ sig_end, ls.length-1 ].min].join("\n")
          # First phone is usually firm phone, second is broker phone
          facts << create_fact("21", :firm_phone, "Firm Phone", phones[0], span, 0.85) if phones[0]
          facts << create_fact("21", :broker_phone, "Broker Phone", phones[1], span, 0.85) if phones[1]
        end
      end

      # MLS LAG numbers are already extracted in extract_name_before_label above

      facts
    end

    def extract_value_above_label(text, label_regex, max_lines_up: 2)
      m = text.match(label_regex)
      return nil unless m

      # Look back a couple lines from the label start
      start = m.begin(0)
      before = text[0...start]
      lines = before.split("\n").last(max_lines_up + 1).map(&:strip).reject(&:empty?)

      # The closest non-empty line above the label is usually the value
      # But skip lines that look like labels or headers
      candidate = lines.reverse.find do |line|
        !line.match?(/MLS|LAG|No|Print|Broker|Firm|Address|Email/i) ||
        line.match?(/\b[A-Z][a-z]+(?:\s+[A-Z][a-z]+){1,2}\b/) # Has a name pattern
      end
      candidate || lines[-1]
    end

    def extract_name_before_label(text, label_regex, lookback: 160)
      m = text.match(label_regex)
      return nil unless m

      start = [ m.begin(0) - lookback, 0 ].max
      window = text[start...m.begin(0)]

      # Grab the last "First Last 12345" pattern in the lookback window
      # (MLS IDs are usually 5-7 digits)
      nm = window.scan(/([A-Z][A-Za-z'.-]+(?:\s+[A-Z][A-Za-z'.-]+)+)\s+(\d{3,7})\b/).last
      return nil unless nm

      { name: nm[0].strip, mls: nm[1].strip, span: window }
    end

    def extract_buyer_seller_names(text)
      facts = []

      # Buyer names: "Buyer Buyer" or "Mister Darcy Elisabeth Darcy"
      buyer_match = text.match(/Buyer\s+Buyer\s*\n\s*([A-Z][a-z]+(?:\s+[A-Z][a-z]+)*)/i)
      if buyer_match && buyer_match[1]
        buyer_name = buyer_match[1].strip
        facts << create_fact("21", :buyer_name, "Buyer Name", buyer_name, extract_context(buyer_match, text), 0.8)
      end

      # Seller names: "Seller Seller" or similar pattern
      seller_match = text.match(/Seller\s+Seller\s*\n\s*([A-Z][a-z]+(?:\s+[A-Z][a-z]+)*)/i)
      if seller_match && seller_match[1]
        seller_name = seller_match[1].strip
        facts << create_fact("21", :seller_name, "Seller Name", seller_name, extract_context(seller_match, text), 0.8)
      end

      facts
    end

    def extract_closing_date(text)
      # Pattern: standalone mm/dd/yyyy line immediately preceding "Closing Date:"
      closing_date_match = text.match(/(\d{1,2}\/\d{1,2}\/\d{4})\s*\n\s*\d+\.\s*Closing Date:/i)
      if closing_date_match && closing_date_match[1]
        date_str = closing_date_match[1]
        # Parse and normalize to MM-DD-YYYY
        begin
          parsed_date = Date.strptime(date_str, "%m/%d/%Y")
          normalized = parsed_date.strftime("%m-%d-%Y")
          Rails.logger.info("HeaderFactsExtractor: Found closing date: #{normalized}")
          create_fact("21", :closing_date, "Closing Date", normalized, closing_date_match[0], 0.95)
        rescue => e
          Rails.logger.warn("HeaderFactsExtractor: Failed to parse closing date #{date_str}: #{e.message}")
          nil
        end
      end
    end

    def extract_closing_date_primary(text)
      # Pattern A: Date BEFORE label (most common in Form 21)
      # "12/24/2025 11. Closing Date:" or "12/24/202 5 11. Closing Date:"
      m = text.match(/(\d{1,2}\/\d{1,2}\/\d{2,4}\s*\d{0,2})\s+\d+\.\s*Closing\s+Date:/i)

      # Pattern B: Label BEFORE date (fallback for other PDFs)
      m ||= text.match(/\d+\.\s*Closing\s+Date:\s*(\d{1,2}\/\d{1,2}\/\d{2,4}\s*\d{0,2})/i)

      # Pattern C: Date on its own line before label
      m ||= text.match(/(\d{1,2}\/\d{1,2}\/\d{2,4}\s*\d{0,2})\s*\n\s*\d+\.\s*Closing\s+Date:/i)

      return nil unless m
      # Clean the date string: remove spaces in year
      mmddyyyy = m[1].gsub(/\s+/, "")
      # Ensure we have a 4-digit year
      if mmddyyyy.match?(/^\d{1,2}\/\d{1,2}\/\d{2}$/)
        # 2-digit year, assume 2000s
        mmddyyyy = mmddyyyy.sub(/\/(\d{2})$/, '/20\1')
      elsif mmddyyyy.match?(/^\d{1,2}\/\d{1,2}\/\d{3}$/)
        # 3-digit year (shouldn't happen, but handle it)
        mmddyyyy = mmddyyyy.sub(/\/(\d{3})$/, '/2\1')
      end

      # Normalize to MM-DD-YYYY format
      begin
        parsed_date = Date.strptime(mmddyyyy, "%m/%d/%Y")
        # Validate year is reasonable
        if parsed_date.year < 1900 || parsed_date.year > 2099
          Rails.logger.warn("HeaderFactsExtractor: Invalid year #{parsed_date.year} in closing date #{mmddyyyy}, skipping")
          return nil
        end
        normalized = parsed_date.strftime("%m-%d-%Y")
        create_fact("21", :close_date, "Closing Date", normalized, extract_context(m, text, window: 200), 0.95)
      rescue => e
        Rails.logger.warn("HeaderFactsExtractor: Failed to parse closing date #{mmddyyyy}: #{e.message}")
        nil
      end
    end

    def extract_agreement_and_mutual_acceptance_dates(text)
      facts = []

      # Agreement Date: "Date: November 03, 2025" (Form 21 signature context)
      agreement_match = text.match(/Date:\s*([A-Za-z]+\s+\d{1,2},\s+\d{4})/i)
      if agreement_match && agreement_match[1]
        begin
          parsed_date = Date.parse(agreement_match[1])
          normalized = parsed_date.strftime("%m-%d-%Y")
          # Store as Date object, not string, for proper date arithmetic
          facts << create_fact("21", :agreement_date, "Agreement Date", parsed_date, agreement_match[0], 0.9)
        rescue => e
          Rails.logger.warn("HeaderFactsExtractor: Failed to parse agreement date: #{e.message}")
        end
      end

      # Mutual Acceptance Date: date in header near MLS No (e.g., "11/5/2025")
      # Look for date pattern near "MLS" or in header area (first 500 chars)
      # Handle dates with spaces in year (e.g., "11/5/202 5" -> "11/5/2025")
      header_area = text[0..500]
      # More flexible pattern: allow spaces in year (will be cleaned by canonicalizer, but handle here too)
      ma_date_match = header_area.match(/(\d{1,2}\/\d{1,2}\/\d{2,4}\s*\d{0,2})/)
      if ma_date_match && ma_date_match[1]
        begin
          # Clean the date string: remove spaces in year
          date_str = ma_date_match[1].gsub(/\s+/, "")
          # Ensure we have a 4-digit year
          if date_str.match?(/^\d{1,2}\/\d{1,2}\/\d{2}$/)
            # 2-digit year, assume 2000s
            date_str = date_str.sub(/\/(\d{2})$/, '/20\1')
          elsif date_str.match?(/^\d{1,2}\/\d{1,2}\/\d{3}$/)
            # 3-digit year (shouldn't happen, but handle it)
            date_str = date_str.sub(/\/(\d{3})$/, '/2\1')
          end

          # Validate year is reasonable (2000-2099) before parsing
          year_match = date_str.match(/\/(\d{4})$/)
          if year_match && (year_match[1].to_i < 2000 || year_match[1].to_i > 2099)
            Rails.logger.warn("HeaderFactsExtractor: Suspicious year #{year_match[1]} in date #{date_str}, skipping")
          else
            parsed_date = Date.strptime(date_str, "%m/%d/%Y")
            # Final validation
            if parsed_date.year < 2000 || parsed_date.year > 2099
              Rails.logger.warn("HeaderFactsExtractor: Parsed date has suspicious year #{parsed_date.year}, original string was #{ma_date_match[1]}")
            else
              # Store as Date object, not string, for proper date arithmetic
              facts << create_fact("21", :mutual_acceptance_date, "Mutual Acceptance Date", parsed_date, ma_date_match[0], 0.85)
            end
          end
        rescue => e
          Rails.logger.warn("HeaderFactsExtractor: Failed to parse mutual acceptance date #{ma_date_match[1]}: #{e.message}")
        end
      end

      facts
    end

    def apply_llm_fallback(facts, canonical_text)
      # Use LLM for null/placeholder values or missing critical fields
      Rails.logger.info("HeaderFactsExtractor: Starting LLM fallback for #{facts.length} facts")

      updated_facts = facts.map do |fact|
        # Only process critical fields that are missing
        critical_fields = [ :purchase_price, :amount, :earnest_money_amount ]
        unless critical_fields.include?(fact[:field_key])
          next fact
        end

        # Skip if value exists and is not a placeholder
        if fact[:value] && fact[:value] != nil && !fact[:value].to_s.match?(/^_{3,}$|^null$/i)
          Rails.logger.debug("HeaderFactsExtractor: Skipping LLM fallback for #{fact[:field_key]} - value already exists: #{fact[:value]}")
          next fact
        end

        Rails.logger.info("HeaderFactsExtractor: Processing LLM fallback for #{fact[:field_key]} (current value: #{fact[:value].inspect})")

        # Get evidence snippet for this field
        snippet = extract_evidence_snippet(canonical_text, fact[:field_key])

        if snippet && @llm_fallback
          Rails.logger.info("HeaderFactsExtractor: Attempting LLM fallback for #{fact[:field_key]} (value: #{fact[:value].inspect}, snippet length: #{snippet.length})")

          llm_result = @llm_fallback.extract_with_llm_fallback(
            fact[:field_key],
            fact[:field_label],
            snippet,
            suspect_value: fact[:value]
          )

          if llm_result && llm_result[:value]
            fact[:value] = llm_result[:value]
            fact[:confidence] = llm_result[:confidence] || 0.7
            fact[:source] = "llm_fallback"
            fact[:raw_text_span] = llm_result[:span] || snippet

            # For purchase_price, also update amount fact in the same iteration
            # Note: We'll handle this after the map by finding and updating the amount fact
            if fact[:field_key] == :purchase_price && llm_result[:value]
              Rails.logger.info("HeaderFactsExtractor: Will update amount fact after processing purchase_price")
            end

            Rails.logger.info("HeaderFactsExtractor: LLM fallback recovered #{fact[:field_key]} = #{llm_result[:value]}")
          else
            Rails.logger.warn("HeaderFactsExtractor: LLM fallback failed for #{fact[:field_key]} - no value returned (llm_result: #{llm_result.inspect})")
          end
        else
          snippet_status = snippet ? "present (#{snippet.length} chars)" : "missing"
          llm_status = @llm_fallback ? "present" : "missing"
          Rails.logger.warn("HeaderFactsExtractor: Cannot use LLM fallback for #{fact[:field_key]} - snippet: #{snippet_status}, llm_fallback: #{llm_status}")
        end

        fact
      end

      # After processing all facts, update amount facts that correspond to purchase_price
      updated_facts.each do |fact|
        if fact[:field_key] == :purchase_price && fact[:value] && fact[:source] == "llm_fallback"
          amount_fact = updated_facts.find { |f| f[:field_key] == :amount }
          if amount_fact && !amount_fact[:value]
            amount_fact[:value] = fact[:value]
            amount_fact[:confidence] = fact[:confidence]
            amount_fact[:source] = "llm_fallback"
            amount_fact[:raw_text_span] = fact[:raw_text_span]
            Rails.logger.info("HeaderFactsExtractor: Updated amount fact = #{fact[:value]} from purchase_price")
          end
        end
      end

      Rails.logger.info("HeaderFactsExtractor: Completed LLM fallback, returning #{updated_facts.length} facts")
      updated_facts
    end

    def extract_evidence_snippet(text, field_key)
      # Extract a relevant snippet around where this field might appear
      # For header fields, focus on first 4000 chars (Form 21 header area)
      header_area = text[0..4000]

      # Try to find anchor phrases for this field
      anchors = case field_key
      when :address, :city_state, :zip
        [ "concerning", "Property", "Address City State Zip" ]
      when :county
        [ "County" ]
      when :parcel_number
        [ "Tax Parcel", "Parcel Number" ]
      when :purchase_price, :amount
        [ "Purchase Price", "6\\.", "Price:", "Purchase" ]
      when :earnest_money_amount
        [ "Earnest Money", "7\\.", "Earnest" ]
      when :title_company
        [ "Title Insurance Company" ]
      when :closing_agent
        [ "Closing Agent" ]
      when :escrow_agent
        [ "Escrow Agent" ]
      else
        []
      end

      # For critical numeric fields, always return a snippet even if anchor not found
      critical_numeric_fields = [ :purchase_price, :amount, :earnest_money_amount ]

      # Find first anchor and extract ±600 chars (wider window for LLM)
      anchors.each do |anchor|
        # Use regex to find anchor (handles escaped patterns like "6\\.")
        anchor_regex = anchor.start_with?("\\") ? /#{anchor}/i : /#{Regexp.escape(anchor)}/i
        anchor_pos = header_area.index(anchor_regex)
        if anchor_pos
          start = [ 0, anchor_pos - 300 ].max
          end_pos = [ header_area.length, anchor_pos + 900 ].min
          snippet = header_area[start..end_pos]
          # Ensure snippet has enough context
          if snippet.length > 100
            Rails.logger.debug("HeaderFactsExtractor: Found snippet for #{field_key} using anchor '#{anchor}' (#{snippet.length} chars)")
            return snippet
          end
        end
      end

      # Fallback: if no anchor found for critical fields, return first 3000 chars (header area)
      if critical_numeric_fields.include?(field_key)
        fallback_snippet = header_area[0..3000]
        if fallback_snippet.length > 100
          Rails.logger.debug("HeaderFactsExtractor: Using fallback snippet for #{field_key} (#{fallback_snippet.length} chars)")
          return fallback_snippet
        end
      end

      nil
    end

    def clean_text(text)
      # Clean checkbox artifacts and non-printable characters AFTER extraction
      text = text.gsub(/[☐☒✘✓✔]/u, "")  # Remove checkbox glyphs
      text = text.gsub(/[^\x20-\x7E\u00A0-\uFFFF]/, " ")  # Remove non-printable chars
      text = text.gsub(/\s+/, " ").strip  # Collapse whitespace
      text
    end

    def create_fact(form_number, field_key, field_label, value, raw_text_span, confidence)
      {
        form_number: "Form #{form_number}",
        form_code: form_number,
        field_key: field_key,
        field_label: field_label,
        value: value,
        raw_text_span: raw_text_span || "",
        page: estimate_page_from_text(raw_text_span || ""),
        confidence: confidence,
        source: "header_extraction"
      }
    end

    def estimate_page_from_text(text)
      # Simple heuristic: if text contains page markers, extract page number
      page_match = text.match(/page\s+(\d+)/i)
      return page_match[1].to_i if page_match
      1  # Default to page 1 for header fields
    end

    def extract_context(match, text, window: 200)
      start = [ 0, match.begin(0) - window ].max
      finish = [ text.length, match.end(0) + window ].min
      text[start..finish]
    end

    def extract_brokerage_firm(text, form_text, type)
      label_patterns = case type
      when :buyer
        [ /Buyer\s+Brokerage\s+Firm/i ]
      when :listing
        [ /Listing\s+Brokerage\s+Firm/i, /Selling\s+Firm/i, /Listing\s+Firm/i, /Brokerage\s+Firm/i ]
      else
        []
      end

      label_patterns.each do |label_regex|
        result = TextExtractionUtility.extract_with_label_anchor(
          text,
          label_regex,
          type: :org,
          form_text: form_text
        )

        return result if result && result[:value]
      end

      nil
    end

    def extract_agent_name(text, form_text)
      label_patterns = [
        /Listing\s+Agent/i,
        /Selling\s+Agent/i,
        /Buyer['']s\s+Agent/i,
        /Broker\s*:\s*/i,
        /Firm\s*:\s*/i
      ]

      label_patterns.each do |label_regex|
        result = TextExtractionUtility.extract_with_label_anchor(
          text,
          label_regex,
          type: :name,
          form_text: form_text
        )

        return result if result && result[:value]
      end

      nil
    end
  end
end
