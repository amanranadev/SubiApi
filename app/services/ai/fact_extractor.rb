module Ai
  class FactExtractor
    require_relative "llm_fallback_extractor"
    require_relative "constraint_parser"

    def initialize(evidence_index, knowledge_pack, ai_service: nil, evidence_resolver: nil, segmenter: nil)
      @evidence_index = evidence_index
      @knowledge_pack = knowledge_pack
      @extracted_facts = []
      @llm_fallback = ai_service ? LlmFallbackExtractor.new(ai_service) : nil
      @evidence_resolver = evidence_resolver
      @segmenter = segmenter
    end

    def extract_facts(text_content, detected_forms: [])
      facts = []

      detected_forms.each do |form_number|
        form_config = @knowledge_pack.get_form_config(form_number)
        next unless form_config

        form_facts = extract_form_facts(text_content, form_number, form_config)
        facts.concat(form_facts)
      end

      facts.concat(extract_generic_facts(text_content))
      facts
    end

    private

    def extract_form_facts(text_content, form_number, form_config)
      facts = []

      # Use normalized text from evidence index for better matching
      normalized_text = @evidence_index.instance_variable_get(:@normalized_text) || text_content

      # Form-scoped extraction: use DocumentSegmenter if available, otherwise fallback to regex splitting
      form_text = text_for_form(form_number, normalized_text, @segmenter)

      Rails.logger.debug("FactExtractor: Extracting Form #{form_number} from #{form_text.length} chars (form-scoped: #{form_text != normalized_text})")

      form_config[:fields].each do |field_key, field_config|
        pattern = field_config[:pattern]
        next unless pattern

        # For critical fields, use span locator first to find the clause window
        # This prevents grabbing wrong "days" numbers from other clauses in the same form
        if (form_number == "21" && [ :earnest_money_delivery, :information_verification ].include?(field_key)) ||
           (form_number == "22A" && field_key == :seller_notice_to_perform) ||
           (form_number == "22VV" && field_key == :insurance_waiver)
          span_fact = extract_with_span_locator(form_text, field_key, field_config, form_number)
          if span_fact
            facts << span_fact
            Rails.logger.debug("FactExtractor: Found #{field_key} = #{span_fact[:value]} via span locator")
            next
          end
        end

        # Try regex pattern on form-specific text (not full document)
        form_text.scan(pattern) do |match|
          match_data = Regexp.last_match

          # Debug logging for 22VV waiver
          if field_key == :insurance_waiver && form_number == "22VV"
            Rails.logger.info("[22VV waiver] match=#{match_data[0]&.[](0..200).inspect} raw_days=#{match[0].inspect}")
          end

          value = extract_value_from_match(match, field_config, form_text, match_data, form_number: form_number, field_key: field_key)

          # Debug logging for 22VV waiver after extraction
          if field_key == :insurance_waiver && form_number == "22VV"
            Rails.logger.info("[22VV waiver] extracted_value=#{value.inspect} default_days=#{field_config[:default_days]}")
          end

          next if value.nil? && field_config[:required]

          # Validate form-local evidence: ensure snippet came from this form's pages
          raw_text_span = extract_context_span(match_data, form_text)
          confidence = calculate_confidence(match_data, field_config)

          # Additional validation: for 22VV, ensure extracted text actually contains 22VV markers
          if form_number == "22VV" && !valid_22vv_span?(raw_text_span)
            Rails.logger.warn("FactExtractor: Rejecting #{field_key} for Form #{form_number} - extracted text doesn't contain 22VV markers")
            next # Skip this fact
          end

          # Reject or downgrade if evidence doesn't match form context
          is_local = form_local_evidence?(form_text, match_data, form_number)
          if !is_local
            # For critical fields, reject cross-form evidence entirely
            if [ :seller_notice_to_perform, :insurance_waiver, :insurance_application, :utilities_agreement ].include?(field_key)
              Rails.logger.warn("FactExtractor: Rejecting #{field_key} for Form #{form_number} - evidence not from this form")
              next # Skip this fact
            else
              # For other fields, downgrade confidence
              confidence = [ confidence * 0.7, 0.5 ].min
              Rails.logger.debug("FactExtractor: Downgraded confidence for #{field_key} due to cross-form evidence")
            end
          end

          # Estimate page and validate it's reasonable
          estimated_page = estimate_page(match_data.begin(0))
          # Ensure page is integer, not string like "Form 21"
          estimated_page = estimated_page.is_a?(Integer) ? estimated_page : 1

          # Get form code from section hint if available (separate from page number)
          # Note: section hints are relative to full document, but we're using form_text chunk
          # For now, use form_number as the primary source since we've already segmented
          section_hint = @evidence_index.get_section_hint(match_data.begin(0)) if @evidence_index.respond_to?(:get_section_hint)
          form_code_from_hint = extract_form_code_from_section_hint(section_hint) if section_hint

          # Ensure form_code is always populated - use form_number as fallback
          # Normalize form_number (remove "Form " prefix if present)
          normalized_form_number = form_number.to_s.gsub(/^Form\s+/i, "").strip
          final_form_code = form_code_from_hint || normalized_form_number || form_number

          evidence_anchors = []
          if @evidence_resolver
            # Use form_text for evidence resolution (relative to form chunk)
            evidence_anchors = @evidence_resolver.resolve_evidence_for_match(
              match_data,
              form_text,
              extractor: field_config[:source] || "filled_field",
              page: estimated_page
            )
          end

          fact = {
            form_number: form_number,
            field_key: field_key,
            field_label: field_config[:label],
            value: value,
            raw_text_span: raw_text_span,
            page: estimated_page,  # Always an integer (1, 2, 3, etc.)
            form_code: final_form_code,  # Always populated: form_code from hint, or normalized form_number, or form_number
            confidence: confidence,
            source: field_config[:source] || "filled_field",
            field_config: field_config
          }

          fact[:evidence] = evidence_anchors.map(&:to_hash) if evidence_anchors.any?
          fact

          if field_config[:extract_forms]
            fact[:extracted_forms] = extract_form_numbers_from_value(value)
          end

          facts << fact
          Rails.logger.debug("FactExtractor: Found #{field_key} = #{value} for Form #{form_number}")
        end

        # If no match, try evidence index fallback (for both dates and days)
        if facts.none? { |f| f[:field_key] == field_key }
          evidence_fact = extract_from_evidence_index(field_key, field_config, form_number)
          if evidence_fact
            facts << evidence_fact
            Rails.logger.debug("FactExtractor: Found #{field_key} = #{evidence_fact[:value]} via evidence index")
          elsif @llm_fallback && should_try_llm_fallback?(field_key, field_config)
            # Tier 2: LLM fallback only for gaps (null or low confidence)
            snippet = extract_snippet_for_llm(normalized_text, field_key, field_config, form_number)
            if snippet
              llm_result = @llm_fallback.extract_with_llm_fallback(
                field_key,
                field_config[:label] || field_key.to_s,
                snippet
              )
              if llm_result && llm_result[:value]
                # Ensure form_code is populated
                normalized_form_number = form_number.to_s.gsub(/^Form\s+/i, "").strip
                section_hint = @evidence_index.get_section_hint(0)
                form_code_from_hint = extract_form_code_from_section_hint(section_hint)
                final_form_code = form_code_from_hint || normalized_form_number || form_number

                facts << {
                  form_number: form_number,
                  field_key: field_key,
                  field_label: field_config[:label],
                  value: llm_result[:value],
                  raw_text_span: llm_result[:span] || snippet,
                  page: estimate_page(0),
                  form_code: final_form_code,  # Always populated
                  confidence: llm_result[:confidence] || 0.7,
                  source: "llm_fallback",
                  field_config: field_config
                }
                Rails.logger.debug("FactExtractor: Found #{field_key} = #{llm_result[:value]} via LLM fallback")
              end
            end
          end
        end
      end

      facts
    end

    def extract_with_span_locator(text, field_key, field_config, form_number)
      # Define anchor keywords for each field
      anchors = case field_key
      when :earnest_money_delivery
        [ "earnest", "money", "delivery", "days", "mutual", "acceptance", "deliver", "agent", "holder" ]
      when :information_verification
        [ "information", "verification", "period", "within", "days", "mutual", "acceptance", "expires" ]
      when :seller_notice_to_perform
        [ "seller", "notice", "perform", "days", "mutual", "acceptance" ]
      when :insurance_waiver
        [ "contingency", "deemed", "waived", "days", "mutual", "acceptance", "unless", "within" ]
      else
        return nil
      end

      # For Form 22A Notice to Perform and Form 22VV waiver, use tight windows
      # to avoid grabbing "5 days" from loan application / insurance application sections
      if field_key == :seller_notice_to_perform
        # Find "Notice to Perform" or "Seller's Notice to Perform" anchor
        notice_match = text.match(/(?:Seller'?s?\s+)?Notice\s+to\s+Perform/i)
        return nil unless notice_match

        # Extract ±400 chars around the anchor (tight window)
        window_start = [ notice_match.begin(0) - 400, 0 ].max
        window_end = [ notice_match.end(0) + 400, text.length ].min
        window = text[window_start...window_end]
      elsif field_key == :insurance_waiver
        # Require section header anchor first (HO Insurance, Form 22VV, or INSURANCE CONTINGENCY)
        header_match = text.match(/HO\s+Insurance|Form\s+22VV|INSURANCE\s+CONTINGENCY/i)
        return nil unless header_match

        # Find "contingency shall be deemed satisfied (waived), unless within ... days" anchor
        # This is the 15-day deadline, distinct from the 5-day application deadline
        # Only search after the header to ensure we're in the right section
        search_start = header_match.end(0)
        search_text = text[search_start..-1]

        waiver_match = search_text.match(/contingency.*?shall\s+be\s+deemed\s+(?:satisfied|waived).*?unless\s+within|contingency.*?deemed\s+(?:satisfied|waived).*?unless\s+within/i)
        return nil unless waiver_match

        # Adjust waiver_match position to absolute position in original text
        waiver_abs_start = search_start + waiver_match.begin(0)
        waiver_abs_end = search_start + waiver_match.end(0)

        # Extract ±400 chars around the anchor (tight window)
        window_start = [ waiver_abs_start - 400, 0 ].max
        window_end = [ waiver_abs_end + 400, text.length ].min
        window = text[window_start...window_end]
      else
        # For Form 21 fields, use keyword clustering approach
        text_lower = text.downcase
        anchor_positions = anchors.map do |anchor|
          positions = []
          text_lower.scan(/#{anchor}/i) do
            positions << Regexp.last_match.begin(0)
          end
          positions
        end.flatten.sort

        return nil if anchor_positions.length < 2

        # Find the first cluster of anchors (within 200 chars of each other)
        window_start = anchor_positions.first
        window_end = anchor_positions.first

        anchor_positions.each do |pos|
          if pos - window_start <= 200
            window_end = pos
          else
            break
          end
        end

        # Extract a window around the cluster (800-1500 chars)
        window_start = [ window_start - 400, 0 ].max
        window_end = [ window_end + 800, text.length ].min
        window = text[window_start...window_end]
      end

      Rails.logger.debug("FactExtractor: Span locator window for #{field_key}: #{window[0..200]}...")

      # Normalize the window for extraction
      window_normalized = window.gsub(/\s+/, " ").strip

      # Extract filled number first - field-specific patterns
      filled_match = case field_key
      when :earnest_money_delivery
        # Prioritize "Delivery Date X days" pattern (most specific)
        # Handle OCR errors where "Delivery Date 5" merges with "7. Earnest Money" -> "Delivery Date 57"
        # Try to extract single digit first, then check if followed by period and "Earnest Money"
        # Also handle "Delivery Date 5\n7. Earnest Money" (split across lines) - check original window
        # Handle "Delivery Date 57. Earnest Money" by extracting first digit only (5 from 57)
        window_normalized.match(/Delivery\s+Date\s+(?<n>\d{1,2})\s+days?\s+after/i) ||
        window_normalized.match(/Delivery\s+Date\s+(?<n>\d)(?=\d\.\s*Earnest)/i) ||  # "Delivery Date 57. Earnest" -> extract 5
        window_normalized.match(/Delivery\s+Date\s+(?<n>\d)(?=\s*\.\s*(?:Earnest|Money|7\.))/i) ||
        window.match(/Delivery\s+Date\s+(?<n>\d)(?=\s*\n\s*7\.\s*Earnest)/i) ||
        window.match(/Delivery\s+Date\s+(?<n>\d)(?=\s*\n\s*\d+\.\s*Earnest)/i) ||
        window_normalized.match(/(?:earnest|money).*?Delivery\s+Date.*?(?<n>\d{1,2})\s+days?\s+after/i) ||
        window_normalized.match(/(?:earnest|delivery).*?(?<n>\d{1,2})\s+days?\s+after\s+mutual\s+acceptance/i) ||
        window_normalized.match(/within\s+(?:_{2,}\s*)?(?<n>\d{1,2})\s+days/i)
      when :information_verification
        # Prioritize "Expires X days" pattern (most specific)
        window_normalized.match(/Expires\s+(?<n>\d{1,2})\s+days?\s+after\s+mutual\s+acceptance/i) ||
        window_normalized.match(/Information\s+Verification.*?Expires\s+(?<n>\d{1,2})\s+days?\s+after/i) ||
        window_normalized.match(/(?:information|verification).*?(?<n>\d{1,2})\s+days?\s+after\s+mutual\s+acceptance/i) ||
        window_normalized.match(/within\s+(?:_{2,}\s*)?(?<n>\d{1,2})\s+days/i)
      when :seller_notice_to_perform
        # Anchor on "Notice to Perform" and capture number immediately tied to it
        # Pattern: Notice to Perform.{0,120}?(\d+)\s+days.*after mutual acceptance
        window_normalized.match(/Notice\s+to\s+Perform.{0,120}?(?<n>\d{1,2})\s+days?\s+.*?after\s+mutual\s+acceptance/i) ||
        window_normalized.match(/At\s+any\s+time\s+(?<n>\d{1,2})\s+days?\s+.*?after\s+mutual\s+acceptance/i)
      when :insurance_waiver
        # Anchor on waiver language: "unless within X days" or "deemed waived...X days"
        window_normalized.match(/unless\s+within\s+(?<n>\d{1,2})\s+.*?days?\s+.*?of\s+mutual\s+acceptance/i) ||
        window_normalized.match(/deemed\s+waived.{0,120}?(?<n>\d{1,2})\s+days?\s+.*?after\s+mutual\s+acceptance/i) ||
        window_normalized.match(/This\s+contingency\s+shall\s+be\s+deemed\s+satisfied\s+or\s+unless\s+within\s+(?<n>\d{1,2})\s+days/i)
      else
        nil
      end

      filled_days = filled_match ? filled_match[:n].to_i : nil

      # Extract parenthetical default: "(10 days if not filled in)"
      default_match = window_normalized.match(/\(\s*(?<n>\d{1,2})\s+days?\s+if\s+not\s+filled\s+in\s*\)/i)
      default_days = default_match ? default_match[:n].to_i : field_config[:default_days]

      # Choose: filled number if present, otherwise default
      offset_days = filled_days || default_days

      if offset_days
        # Extract a more precise raw_text_span around the actual clause
        # Find the position of the number or "days" keyword in the original window
        clause_start = window.index(filled_match.to_s) if filled_match
        clause_start ||= window.index(/\d+\s+days/i)
        clause_start ||= 0

        # Extract a tight window around the clause (100 chars before, 200 after)
        precise_start = [ clause_start - 100, 0 ].max
        precise_end = [ clause_start + 300, window.length ].min
        precise_text = window[precise_start...precise_end].strip

        # Parse structured constraint from clause text
        constraint = ConstraintParser.parse_clause_constraint(
          precise_text,
          field_key,
          field_config,
          trigger_type: field_config[:trigger_event]
        )

        fact = {
          form_number: form_number,
          field_key: field_key,
          field_label: field_config[:label],
          value: offset_days,
          raw_text_span: precise_text.length > 20 ? precise_text : window[0..400], # Store actual clause text
          page: estimate_page(window_start),
          confidence: filled_days ? 0.9 : 0.6, # Higher confidence if filled number found
          source: filled_days ? "filled_field" : "default_fallback",
          field_config: field_config
        }

        # Add constraint if parsed successfully
        fact[:constraint] = constraint if constraint

        return fact
      end

      nil
    end

    def extract_from_evidence_index(field_key, field_config, form_number, form_text = nil)
      # Use form_text if provided, otherwise fall back to full normalized text
      search_text = form_text || @evidence_index.instance_variable_get(:@normalized_text)
      # Use evidence index to find numbers/dates near field labels
      field_label_lower = field_config[:label].downcase

      # For date fields, search for dates
      if field_config[:label]&.match?(/date|Date/i)
        dates = @evidence_index.find_dates_in_context(field_label_lower)
        if dates.any?
          relevant_date = dates.find { |d| d[:parsed] && d[:parsed].is_a?(Date) }
          if relevant_date
            return {
              form_number: form_number,
              field_key: field_key,
              field_label: field_config[:label],
              value: relevant_date[:parsed],
              raw_text_span: relevant_date[:context_snippet],
              page: relevant_date[:page],
              confidence: 0.8,
              source: "evidence_index",
              field_config: field_config
            }
          end
        end
      end

      # For day count fields, search for numbers
      if field_config[:default_days] || field_config[:offset_rule]
        numbers = @evidence_index.find_numbers_in_context(field_label_lower)
        if numbers.any?
          # Filter numbers to only those relevant to this specific field
          # For Information Verification, exclude "thereafter" contexts (from Lead Disclosure)
          relevant_numbers = numbers.select do |n|
            context = n[:context_snippet].downcase
            # For Information Verification, require "after mutual acceptance" or "expires" and exclude "thereafter"
            if field_label_lower.include?("information verification")
              (context.include?("after mutual acceptance") || context.include?("expires")) &&
              !context.include?("thereafter")
            # For Earnest Money, require "after mutual acceptance" or "delivery date"
            elsif field_label_lower.include?("earnest") || field_label_lower.include?("delivery")
              (context.include?("after mutual acceptance") ||
               (context.include?("delivery") && context.include?("date")) ||
               context.match?(/delivery\s+date\s+\d+\s+days/i))
            # For Initial Inspection Period, prioritize "10 days" patterns and exclude "5 days" from additional inspections
            elsif field_label_lower.include?("initial inspection") || field_label_lower.include?("inspection period")
              # Prioritize patterns with "10 days if not filled in" or "initial inspection period"
              (context.include?("10 days if not filled") ||
               context.include?("initial inspection period") ||
               (context.include?("within") && context.include?("days") && !context.include?("additional"))) &&
              !context.include?("additional inspection") &&
              !context.match?(/5\s+days?\s+if\s+not\s+filled/i)
            else
              true
            end
          end

          # If no relevant numbers found with strict filtering, try looser filtering
          if relevant_numbers.empty? && (field_label_lower.include?("information verification") || field_label_lower.include?("earnest") || field_label_lower.include?("delivery"))
            relevant_numbers = numbers.select do |n|
              context = n[:context_snippet].downcase
              # Just exclude "thereafter" for Information Verification
              if field_label_lower.include?("information verification")
                !context.include?("thereafter")
              else
                true
              end
            end
          end

          # Prioritize numbers that appear BEFORE default text (filled-in values)
          filled_in_numbers = relevant_numbers.select do |n|
            context = n[:context_snippet].downcase
            !context.match?(/#{n[:number]}\s+days?\s*(?:if\s+not\s+filled|if\s+blank|if\s+not\s+filled\s+in)/i)
          end

          # For Earnest Money, filter out numbers that are clearly wrong (like "0" from header)
          if field_label_lower.include?("earnest") || field_label_lower.include?("delivery")
            filled_in_numbers = filled_in_numbers.reject { |n| n[:number] == 0 }
            relevant_numbers = relevant_numbers.reject { |n| n[:number] == 0 }
          end

          # If we found filled-in numbers, use those; otherwise use any relevant number
          candidates = filled_in_numbers.any? ? filled_in_numbers : relevant_numbers

          # Find the most relevant number (prefer days context, prefer larger numbers for filled-in)
          relevant_number = candidates.find { |n| n[:is_days] && n[:number] > 0 } ||
                           candidates.find { |n| n[:number] > 0 }
          if relevant_number
            Rails.logger.debug("FactExtractor: Found #{field_key} = #{relevant_number[:number]} from context: #{relevant_number[:context_snippet][0..100]}...")

            # Parse structured constraint from context snippet
            constraint = ConstraintParser.parse_clause_constraint(
              relevant_number[:context_snippet],
              field_key,
              field_config,
              trigger_type: field_config[:trigger_event]
            )

            fact = {
              form_number: form_number,
              field_key: field_key,
              field_label: field_config[:label],
              value: relevant_number[:number],
              raw_text_span: relevant_number[:context_snippet],
              page: relevant_number[:page],
              confidence: 0.8,
              source: "evidence_index",
              field_config: field_config
            }

            # Add constraint if parsed successfully
            fact[:constraint] = constraint if constraint

            return fact
          end
        end
      end

      nil
    end

    def should_try_llm_fallback?(field_key, field_config)
      # Only use LLM for specific field types that benefit from it
      # Skip for date fields (handled by deadline engine) and high-confidence fields
      return false if field_config[:offset_rule] # Skip deadline fields
      return false if [ :contract_date, :offer_expiration_date, :closing_date ].include?(field_key)

      # Use LLM for text fields that might be ambiguous
      [ :address, :county, :city, :title_company, :closing_agent, :escrow_agent ].include?(field_key)
    end

    def extract_snippet_for_llm(text, field_key, field_config, form_number)
      # Extract a local snippet around where we expect the field to be
      # Use field label to find approximate location
      label = field_config[:label] || field_key.to_s
      label_match = text.match(/#{Regexp.escape(label)}/i)
      return nil unless label_match

      # Extract ±500 chars around the label
      start_pos = [ label_match.begin(0) - 500, 0 ].max
      end_pos = [ label_match.end(0) + 500, text.length ].min
      text[start_pos...end_pos]
    end

    def text_for_form(form_number, canonical_text, segmenter)
      return canonical_text unless segmenter

      seg = segmenter.segments.find { |s| s[:form_number].to_s.upcase == form_number.to_s.upcase }
      return canonical_text unless seg && seg[:start] && seg[:end]

      canonical_text[seg[:start]...seg[:end]]
    end

    def split_into_forms(full_text)
      # Split document by form boundaries to prevent cross-form matching
      chunks = {}
      form_header_pattern = /\bForm\s+(?<code>\d{2}[A-Z]{0,2})\b/xi

      matches = full_text.enum_for(:scan, form_header_pattern).map { Regexp.last_match }.to_a
      return chunks if matches.empty?

      matches.each_with_index do |m, idx|
        code = m[:code].upcase
        start_pos = m.begin(0)
        end_pos = (idx + 1 < matches.size) ? matches[idx + 1].begin(0) : full_text.length
        chunks[code] = full_text[start_pos...end_pos]
        Rails.logger.debug("FactExtractor: Form #{code} chunk: #{start_pos} to #{end_pos} (#{end_pos - start_pos} chars)")
      end

      chunks
    end

    def valid_22vv_span?(span)
      # Validate that extracted text actually belongs to Form 22VV
      # This prevents matching Form 22A waiver text for Form 22VV
      return false if span.nil?

      s = span.to_s.downcase
      s.include?("homeowner insurance") ||
      s.include?("form 22vv") ||
      s.include?("insurance contingency") ||
      s.include?("ho insurance")
    end

    def form_local_evidence?(text, match_data, form_number)
      # Check if the evidence snippet is from the correct form's context
      # Look for form markers near the match
      snippet_start = [ match_data.begin(0) - 500, 0 ].max
      snippet_end = [ match_data.end(0) + 500, text.length ].min
      snippet = text[snippet_start...snippet_end]

      # Check for form number in snippet
      form_patterns = {
        "21" => /Form\s+21|Purchase\s+and\s+Sale\s+Agreement/i,
        "22A" => /Form\s+22A|22A\s*\(Financing\)|Financing\s+Contingency/i,
        "22VV" => /Form\s+22VV|22VV\s*\(HO\s+Insurance\)|HO\s+Insurance|Homeowner\s+Insurance/i,
        "22K" => /Form\s+22K|22K\s*\(Utilities\)/i,
        "22D" => /Form\s+22D|22D\s*\(Optional\s+Clauses\)/i,
        "35" => /Form\s+35|35\s*\(Inspection\)|Inspection\s+Addendum/i
      }

      pattern = form_patterns[form_number]
      return true unless pattern # If no pattern, allow it (generic fields)

      # Evidence is local if form marker appears in snippet
      snippet.match?(pattern)
    end

    def extract_generic_facts(text_content)
      facts = []

      # Use normalized text from evidence index
      normalized_text = @evidence_index.instance_variable_get(:@normalized_text) || text_content

      # Extract explicit mutual acceptance date
      mutual_acceptance_pattern = /mutual\s+acceptance\s+date[:\s]*([0-9]{1,2}[\/-][0-9]{1,2}[\/-][0-9]{4})/i
      if (match = normalized_text.match(mutual_acceptance_pattern))
        parsed_date = DateCalculationService.parse_date(match[1])
        if parsed_date
          facts << {
            form_number: nil,
            field_key: :mutual_acceptance_date,
            field_label: "Mutual Acceptance Date",
            value: parsed_date,
            raw_text_span: extract_context_span(match, normalized_text),
            page: estimate_page(match.begin(0)),
            confidence: 1.0,
            source: "explicit_label"
          }
          Rails.logger.debug("FactExtractor: Found explicit mutual acceptance date: #{parsed_date}")
        end
      end

      # Extract closing date (generic pattern that works across forms)
      # Try multiple patterns to handle variations, including date-above-label (WA Form 21 table layout)
      closing_date_patterns = [
        # WA Form 21 PSA can extract with the date *above* the label due to table reading order:
        #   "12/24/2025\n11. Closing Date"
        /([0-9]{1,2}[\/-][0-9]{1,2}[\/-][0-9]{4})\s*(?:\n|\s)+\s*\d{1,2}\.\s*Closing\s+Date\b/i,
        # Same-line patterns (value after label)
        /Closing\s+Date[:\s]*([0-9]{1,2}[\/-][0-9]{1,2}[\/-][0-9]{4})/i,
        /Closing\s+Date[:\s]*([0-9]{1,2}\s*[\/-]\s*[0-9]{1,2}\s*[\/-]\s*[0-9]{4})/i,  # Allow spaces around separators
        /Closing[:\s]*([0-9]{1,2}[\/-][0-9]{1,2}[\/-][0-9]{4})/i,
        /11\.\s*Closing\s+Date[:\s]*([0-9]{1,2}[\/-][0-9]{1,2}[\/-][0-9]{4})/i,  # Form 21 Specific Term 11
        # Date-above-label patterns (WA Form 21 table layout - value on line above label)
        /([0-9]{1,2}[\/-][0-9]{1,2}[\/-][0-9]{4})\s*\n\s*Closing\s+Date/i,
        /([0-9]{1,2}\s*[\/-]\s*[0-9]{1,2}\s*[\/-]\s*[0-9]{4})\s*\n\s*Closing\s+Date/i
      ]

      closing_date_patterns.each do |pattern|
        if (match = normalized_text.match(pattern))
          parsed_date = DateCalculationService.parse_date(match[1])
          if parsed_date
            # Try to infer form code from context (likely Form 21 for closing date)
            section_hint = @evidence_index.get_section_hint(match.begin(0))
            form_code = extract_form_code_from_section_hint(section_hint) || "21"

            facts << {
              form_number: "21",
              field_key: :closing_date,
              field_label: "Closing Date",
              value: parsed_date,
              raw_text_span: extract_context_span(match, normalized_text),
              page: estimate_page(match.begin(0)),
              form_code: form_code,
              confidence: 0.9,
              source: "filled_field"
            }
            Rails.logger.info("FactExtractor: Found closing date: #{parsed_date} using pattern: #{pattern.inspect}")
            break # Only extract once
          end
        end
      end

      # If no closing date found, log a warning
      if facts.none? { |f| f[:field_key] == :closing_date }
        Rails.logger.warn("FactExtractor: No closing date found. Searched with #{closing_date_patterns.length} patterns.")
      end

      # Extract mutual acceptance date (if present as explicit field)
      # Try multiple patterns including date-above-label (WA Form 21 table layout)
      mutual_acceptance_patterns = [
        # Same-line patterns (value after label)
        /mutual\s+acceptance\s+date[:\s]*([0-9]{1,2}[\/-][0-9]{1,2}[\/-][0-9]{4})/i,
        /Mutual\s+Acceptance\s+Date[:\s]*([0-9]{1,2}[\/-][0-9]{1,2}[\/-][0-9]{4})/i,
        # Date-above-label patterns (value on line above label)
        /([0-9]{1,2}[\/-][0-9]{1,2}[\/-][0-9]{4}).{0,50}mutual\s+acceptance\s+date/i,
        /([0-9]{1,2}\s*[\/-]\s*[0-9]{1,2}\s*[\/-]\s*[0-9]{4}).{0,50}mutual\s+acceptance\s+date/i
      ]

      mutual_acceptance_patterns.each do |pattern|
        if (match = normalized_text.match(pattern))
          parsed_date = DateCalculationService.parse_date(match[1])
          if parsed_date
            section_hint = @evidence_index.get_section_hint(match.begin(0))
            form_code = extract_form_code_from_section_hint(section_hint) || "21"

            facts << {
              form_number: "21",
              field_key: :mutual_acceptance_date,
              field_label: "Mutual Acceptance Date",
              value: parsed_date,
              raw_text_span: extract_context_span(match, normalized_text),
              page: estimate_page(match.begin(0)),
              form_code: form_code,
              confidence: 0.85,
              source: "filled_field"
            }
            Rails.logger.info("FactExtractor: Found mutual acceptance date: #{parsed_date} using pattern: #{pattern.inspect}")
            break # Only extract once
          end
        end
      end

      # Extract signature dates
      signature_dates = extract_signature_dates(normalized_text)
      Rails.logger.debug("FactExtractor: Found #{signature_dates.length} signature dates")
      signature_dates.each do |sig_date|
        # Signature dates are typically from Form 21 (main PSA)
        section_hint = @evidence_index.get_section_hint(0) # Approximate - signatures usually in main PSA
        form_code = extract_form_code_from_section_hint(section_hint) || "21"

        facts << {
          form_number: "21",
          field_key: :signature_date,
          field_label: "Signature Date",
          value: sig_date[:date],
          raw_text_span: sig_date[:context],
          page: sig_date[:page],
          form_code: form_code,
          confidence: 0.8,
          source: "signature_block"
        }
        Rails.logger.debug("FactExtractor: Signature date: #{sig_date[:date]} from #{sig_date[:context][0..50]}...")
      end

      facts
    end

    def extract_value_from_match(match, field_config, text_content, match_data, form_number: nil, field_key: nil)
      raw_value = if match.is_a?(Array)
        # Prioritize specific capture groups if defined in field_config
        if field_config[:value_capture_group] && match[field_config[:value_capture_group] - 1]
          match[field_config[:value_capture_group] - 1]
        else
          # Find the first non-nil, non-empty string in the match array
          match.compact.find { |m| m.is_a?(String) && m.strip.present? }
        end
      else
        match
      end

      # Aggressive normalization: handle spaced/underscore digits like "1 5" or "1_5" for numeric fields
      if raw_value.is_a?(String) && raw_value.match?(/[\d\s_]+/) && (field_config[:default_days] || field_config[:offset_rule])
        raw = raw_value.to_s
        digits = raw.gsub(/[^0-9]/, "")  # Remove all non-digits: "3 2" -> "32", "1_5" -> "15"
        normalized_value = digits.present? ? digits : raw

        # Sanity clamp for 22VV insurance_waiver: valid offsets are 1-30 days
        if (form_number == "22VV" && field_key == :insurance_waiver) || field_config[:label]&.match?(/Insurance.*?Waiver|Contingency.*?Waiver/i)
          days_i = normalized_value.to_i
          if days_i < 1 || days_i > 30
            Rails.logger.warn("FactExtractor: Rejecting suspicious 22VV waiver days=#{days_i} (raw='#{raw}'); falling back to default #{field_config[:default_days]}")
            raw_value = nil  # forces default_days below
          else
            raw_value = normalized_value  # use normalized value
          end
        else
          raw_value = normalized_value if digits.present?  # normalize for other numeric fields too
        end
      end

      # Handle blank fields with defaults: if raw_value is blank/underscores, use default
      if (raw_value.nil? || (raw_value.is_a?(String) && (raw_value.strip.empty? || raw_value.strip.match?(/^_+$/)))) && field_config[:default_days]
        Rails.logger.debug("FactExtractor: Blank field '#{field_config[:label]}', using default #{field_config[:default_days]} days")
        return field_config[:default_days]
      end

      # Fallback to searching evidence index if raw_value is still nil or empty
      if raw_value.nil? || (raw_value.is_a?(String) && raw_value.strip.empty?)
        if field_config[:label] && match_data
          # Search for numbers/dates near the field label in the evidence index
          found_evidence = @evidence_index.find_tokens_near_text(
            field_config[:label],
            match_data.begin(0),
            type: (field_config[:label].match?(/date|Date/i) ? :date : :number)
          )
          if found_evidence.any?
            # Prioritize parsed value if available, otherwise raw
            token = found_evidence.first
            raw_value = if token[:parsed] && token[:parsed].is_a?(Date)
              token[:parsed]
            elsif token[:number]
              token[:number]
            else
              token[:raw]
            end
            Rails.logger.debug("FactExtractor: Found value '#{raw_value}' for '#{field_config[:label]}' via evidence index fallback.")
          end
        end
      end

      return nil if raw_value.nil?

      if field_config[:label]&.match?(/date|Date/i)
        if raw_value.is_a?(String)
          cleaned_value = raw_value.gsub(/\s+/, "")
          parsed = DateCalculationService.parse_date(cleaned_value)
          return parsed if parsed
          parsed = DateCalculationService.parse_date(raw_value)
          return parsed if parsed
          begin
            return Date.parse(raw_value) if raw_value.match?(/[A-Z][a-z]+\s+\d{1,2},?\s+\d{4}/)
          rescue
            # Fall through to return raw value
          end
          raw_value
        elsif raw_value.is_a?(Date)
          raw_value
        else
          raw_value
        end
      elsif raw_value.to_s.match?(/^\d+$/) && (field_config[:default_days] || field_config[:offset_rule])
        raw_value.to_i
      else
        raw_value
      end
    end

    def extract_context_span(match_data, text_content, window: 100)
      start_pos = [ match_data.begin(0) - window, 0 ].max
      end_pos = [ match_data.end(0) + window, text_content.length ].min
      text_content[start_pos...end_pos].strip
    end

    def estimate_page(position)
      # Always return an integer for page number (1, 2, 3, etc.)
      # Page estimation is approximate - we don't have precise page mapping from text position
      # For now, default to 1. In the future, this could use PDF coordinate mapping.
      1
    end

    def extract_form_code_from_section_hint(section_hint)
      # Extract form code from section hint like "Form 21" -> "21", "Form 22A" -> "22A"
      return nil unless section_hint
      return nil if section_hint.is_a?(Integer)

      match = section_hint.to_s.match(/Form\s+(\d+[A-Z]*)/i)
      match ? match[1] : nil
    end

    def calculate_confidence(match_data, field_config)
      base_confidence = case field_config[:source]
      when "filled_field"
        0.9
      when "explicit_label"
        1.0
      when "body_clause"
        0.7
      when "signature_block"
        0.8
      else
        0.6
      end

      base_confidence
    end

    def extract_form_numbers_from_value(value)
      return [] unless value.is_a?(String)

      value.scan(/(\d+[A-Z]+)/i).flatten.map(&:upcase).uniq
    end

    def extract_signature_dates(text_content)
      dates = []

      # Use evidence index date tokens first (more reliable)
      date_tokens = @evidence_index.date_tokens.select do |token|
        context_lower = token[:context_snippet].downcase
        # Look for dates in signature blocks - check for signature-related keywords
        has_signature_context = context_lower.include?("signature") ||
                                context_lower.include?("buyer") ||
                                context_lower.include?("seller") ||
                                context_lower.include?("initial") ||
                                context_lower.match?(/\d{1,2}[\/-]\d{1,2}[\/-]\d{4}/)
        # Exclude dates that are clearly not signatures
        not_excluded = !context_lower.include?("expiration") &&
                       !context_lower.include?("closing date") &&
                       !context_lower.include?("offer expiration")
        has_signature_context && not_excluded
      end

      Rails.logger.debug("FactExtractor: Checking #{date_tokens.length} date tokens for signature context")

      date_tokens.each do |token|
        if token[:parsed] && token[:parsed].is_a?(Date)
          dates << {
            date: token[:parsed],
            context: token[:context_snippet],
            page: token[:page]
          }
        end
      end

      # Fallback to regex if evidence index didn't find dates
      if dates.empty?
        Rails.logger.debug("FactExtractor: No signature dates from evidence index, trying regex fallback")
        main_psa_text = text_content.split(/addenda\b|form\s+22|form\s+35/i, 2).first || text_content

        # Look for dates near signature-related text
        signature_pattern = /(?:buyer|seller|signature|initial).*?([0-9]{1,2}[\/-][0-9]{1,2}[\/-][0-9]{2,4})|([0-9]{1,2}[\/-][0-9]{1,2}[\/-][0-9]{2,4}).*?(?:buyer|seller|signature|initial)/i
        main_psa_text.scan(signature_pattern) do |match|
          date_str = match[0] || match[1]
          next unless date_str

          date = DateCalculationService.parse_date(date_str)
          if date
            match_data = Regexp.last_match
            dates << {
              date: date,
              context: extract_context_span(match_data, main_psa_text),
              page: estimate_page(match_data.begin(0))
            }
          end
        end
      end

      # Remove duplicates and return
      unique_dates = dates.uniq { |d| d[:date] }
      Rails.logger.debug("FactExtractor: Extracted #{unique_dates.length} unique signature dates: #{unique_dates.map { |d| d[:date] }.join(', ')}")
      unique_dates
    end
  end
end
