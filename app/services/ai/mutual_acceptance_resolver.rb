module Ai
  class MutualAcceptanceResolver
    def initialize(text_content, evidence_index, segmenter)
      @text_content = text_content
      @evidence_index = evidence_index
      @segmenter = segmenter
    end

    def resolve
      candidates = find_candidates
      return nil if candidates.empty?

      chosen = choose_best_candidate(candidates)
      chosen ? chosen[:date].strftime("%m-%d-%Y") : nil
    end

    def resolve_with_confidence
      candidates = find_candidates
      return { date: nil, confidence: 0.0, reason: "No candidates found" } if candidates.empty?

      chosen = choose_best_candidate(candidates)

      if chosen
        {
          date: chosen[:date].strftime("%m-%d-%Y"),
          confidence: chosen[:confidence],
          reason: chosen[:reason],
          candidates: candidates.map { |c| { date: c[:date].strftime("%m-%d-%Y"), source: c[:source] } }
        }
      else
        { date: nil, confidence: 0.0, reason: "Could not determine best candidate" }
      end
    end

    private

    def find_candidates
      candidates = []

      explicit_label = find_explicit_mutual_acceptance
      candidates << explicit_label if explicit_label

      main_psa_signatures = find_main_psa_signatures
      candidates.concat(main_psa_signatures)

      offer_expiration = find_offer_expiration_date
      candidates << offer_expiration if offer_expiration

      candidates.uniq { |c| c[:date] }
    end

    def find_explicit_mutual_acceptance
      # Use normalized text for better matching
      normalized_text = @evidence_index.instance_variable_get(:@normalized_text) || @text_content

      # Priority 1: Form 34 (Addendum/Amendment) can override mutual acceptance date
      # Pattern: "The date this addendum is signed by all parties is the date of mutual acceptance"
      form_34_pattern = /Form\s+34.*?The\s+date\s+this\s+addendum\s+is\s+signed\s+by\s+all\s+parties\s+is\s+the\s+date\s+of\s+mutual\s+acceptance.*?(\d{1,2}[\/-]\d{1,2}[\/-]\d{4})/im
      if (match = normalized_text.match(form_34_pattern))
        date = DateCalculationService.parse_date(match[1])
        if date
          return {
            date: date,
            source: "form_34_mutual_acceptance_override",
            confidence: 0.95,
            reason: "Form 34 explicitly sets mutual acceptance date"
          }
        end
      end

      # Priority 2: Explicit "Mutual Acceptance Date" label
      pattern = /mutual\s+acceptance\s+date[:\s]*([0-9]{1,2}[\/-][0-9]{1,2}[\/-][0-9]{4})/i
      match = normalized_text.match(pattern)

      if match
        date = DateCalculationService.parse_date(match[1])
        if date
          return {
            date: date,
            source: "explicit_mutual_acceptance_label",
            confidence: 1.0,
            reason: "Found explicit 'Mutual Acceptance Date' label"
          }
        end
      end

      nil
    end

    def find_main_psa_signatures
      main_psa_text = @segmenter.main_psa_text
      return [] if main_psa_text.nil? || main_psa_text.empty?

      dates = []
      normalized_text = @evidence_index.instance_variable_get(:@normalized_text) || main_psa_text

      # Use evidence index date tokens with larger context window (±200 chars)
      @evidence_index.date_tokens.each do |token|
        next unless token[:parsed] && token[:parsed].is_a?(Date)

        # Build larger context window around token position
        position = token[:position]
        context_start = [ position - 200, 0 ].max
        context_end = [ position + 200, normalized_text.length ].min
        large_context = normalized_text[context_start...context_end]
        context_lower = large_context.downcase

        # Look for dates near signature-related keywords in larger context
        if (context_lower.include?("signature") ||
            context_lower.include?("buyer") ||
            context_lower.include?("seller") ||
            context_lower.include?("initial") ||
            context_lower.include?("acceptance")) &&
           !context_lower.include?("expiration") &&
           !context_lower.include?("closing date")
          dates << {
            date: token[:parsed],
            source: "main_psa_signature",
            confidence: 0.9,
            reason: "Found signature date in main PSA via evidence index with large context"
          }
        end
      end

      # Fallback to multiline regex if evidence index didn't find dates
      if dates.empty?
        # Enable multiline matching (/im) so . matches newlines
        signature_pattern = /(?:buyer|seller|signature|initial|acceptance).*?([0-9]{1,2}[\/-][0-9]{1,2}[\/-][0-9]{2,4})|([0-9]{1,2}[\/-][0-9]{1,2}[\/-][0-9]{2,4}).*?(?:buyer|seller|signature|initial|acceptance)/im

        normalized_text.scan(signature_pattern) do |match|
          date_str = match[0] || match[1]
          next unless date_str

          date = DateCalculationService.parse_date(date_str)
          if date
            dates << {
              date: date,
              source: "main_psa_signature",
              confidence: 0.8,
              reason: "Found signature date in main PSA via multiline regex"
            }
          end
        end
      end

      if dates.any?
        latest = dates.max_by { |d| d[:date] }
        latest[:confidence] = 0.9
        latest[:reason] = "Latest signature date in main PSA"
        [ latest ]
      else
        []
      end
    end

    def find_offer_expiration_date
      # Use normalized text for better matching
      normalized_text = @evidence_index.instance_variable_get(:@normalized_text) || @text_content

      # Pattern 1: Date after "Offer Expiration Date:" (standard format)
      # Skip this pattern - we want the date BETWEEN MLS No. and Offer Expiration Date
      # pattern1 = /offer\s+expiration\s+date[:\s]*([0-9]{1,2}[\/-][0-9]{1,2}[\/-][0-9]{4})/i
      # match = normalized_text.match(pattern1)
      #
      # if match
      #   date = DateCalculationService.parse_date(match[1])
      #   if date
      #     return {
      #       date: date,
      #       source: "offer_expiration",
      #       confidence: 0.8,
      #       reason: "Found offer expiration date after label"
      #     }
      #   end
      # end

      # Pattern 2: Date between "MLS No." and "Offer Expiration Date" (common in WA PSAs)
      # Format: "MLS No.: _____ 11/5/2025 Offer Expiration Date: _____"
      # Allow more whitespace and newlines between date and "Offer Expiration Date"
      pattern2 = /MLS\s+No\.\s*[:\s_]+.{0,300}?(\d{1,2}[\/\-]\d{1,2}[\/\-]\d{2,4})\s+.*?Offer\s+Expiration\s+Date/i
      match = normalized_text.match(pattern2)

      if match
        date_str = match[1]
        Rails.logger.debug("MutualAcceptanceResolver: Found date string '#{date_str}' between MLS No. and Offer Expiration Date")
        date = DateCalculationService.parse_date(date_str)
        if date && date.year >= 2020 && date.year <= 2030
          Rails.logger.info("MutualAcceptanceResolver: Parsed date as #{date.strftime("%m-%d-%Y")} from string '#{date_str}'")
          return {
            date: date,
            source: "offer_expiration",
            confidence: 0.85,
            reason: "Found date on MLS/Offer Expiration line (mutual acceptance anchor)"
          }
        else
          Rails.logger.warn("MutualAcceptanceResolver: Failed to parse date '#{date_str}' or year out of range")
        end
      end

      nil

      # Also try to find Form 21 "Date" field as a fallback
      form_21_date_pattern = /^Date[:\s]*([A-Z][a-z]+\s+\d{1,2},?\s+\d{4})|^Date[:\s]*([0-9]{1,2}[\/-][0-9]{1,2}[\/-][0-9]{4})/i
      match = normalized_text.match(form_21_date_pattern)
      if match
        date_str = match[1] || match[2]
        date = if date_str.match?(/[A-Z][a-z]+\s+\d{1,2},?\s+\d{4}/)
          begin
            Date.parse(date_str)
          rescue
            nil
          end
        else
          DateCalculationService.parse_date(date_str)
        end

        if date
          return {
            date: date,
            source: "form_21_date",
            confidence: 0.6,
            reason: "Found Form 21 Date field (contract date, used as last resort fallback)"
          }
        end
      end

      nil
    end

    def choose_best_candidate(candidates)
      return nil if candidates.empty?
      return candidates.first if candidates.length == 1

      # Priority 1: Explicit mutual acceptance label (highest confidence)
      explicit = candidates.find { |c| c[:source] == "explicit_mutual_acceptance_label" }
      return explicit if explicit

      # Priority 2: Offer expiration date (common in WA PSAs - this is the mutual acceptance date)
      offer_expiration = candidates.find { |c| c[:source] == "offer_expiration" }
      return offer_expiration if offer_expiration

      # Priority 3: Main PSA signature dates (latest signature)
      main_psa = candidates.select { |c| c[:source] == "main_psa_signature" }
      return main_psa.max_by { |c| c[:date] } if main_psa.any?

      # Priority 4: Form 21 date (contract date - lowest priority, often NOT mutual acceptance)
      form_21_date = candidates.find { |c| c[:source] == "form_21_date" }
      return form_21_date if form_21_date

      # Fallback: highest confidence, then latest date
      candidates.max_by { |c| [ c[:confidence], c[:date] ] }
    end
  end
end
