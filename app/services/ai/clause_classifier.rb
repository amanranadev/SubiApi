module Ai
  class ClauseClassifier
    CLAUSE_TYPES = [
      "earnest_money_delivery",
      "inspection_period",
      "hoa_seller_delivery",
      "hoa_buyer_review",
      "loan_application",
      "financing_deadline",
      "title_review",
      "appraisal_notice",
      "seller_notice_to_perform",
      "closing_date",
      "contract_outside_date"
    ].freeze

    def initialize(ai_service)
      @ai_service = ai_service
    end

    def classify_clause(clause_text, evidence_context: {})
      return nil if clause_text.nil? || clause_text.strip.empty?

      regex_result = try_regex_classification(clause_text)
      return regex_result if regex_result

      ai_result = try_ai_classification(clause_text, evidence_context)
      ai_result || build_unknown_clause(clause_text)
    end

    private

    def try_regex_classification(clause_text)
      text_lower = clause_text.downcase

      if text_lower.match?(/earnest\s+money|delivery\s+date.*days.*mutual\s+acceptance/i)
        return build_clause_semantics(
          clause_type: "earnest_money_delivery",
          trigger: "mutual_acceptance",
          offset: extract_offset(clause_text),
          responsible: "buyer"
        )
      end

      if text_lower.match?(/inspection.*days.*mutual\s+acceptance|initial\s+inspection\s+period/i)
        return build_clause_semantics(
          clause_type: "inspection_period",
          trigger: "mutual_acceptance",
          offset: extract_offset(clause_text),
          responsible: "buyer"
        )
      end

      if text_lower.match?(/hoa.*seller.*deliver|seller.*provide.*hoa/i)
        return build_clause_semantics(
          clause_type: "hoa_seller_delivery",
          trigger: "mutual_acceptance",
          offset: extract_offset(clause_text),
          responsible: "seller"
        )
      end

      if text_lower.match?(/hoa.*buyer.*review|buyer.*review.*hoa/i)
        return build_clause_semantics(
          clause_type: "hoa_buyer_review",
          trigger: "receipt_of_hoa_docs",
          offset: extract_offset(clause_text),
          responsible: "buyer"
        )
      end

      if text_lower.match?(/loan\s+application|apply\s+for\s+loan/i)
        return build_clause_semantics(
          clause_type: "loan_application",
          trigger: "mutual_acceptance",
          offset: extract_offset(clause_text),
          responsible: "buyer"
        )
      end

      if text_lower.match?(/closing\s+date|close.*days.*after|close.*days.*before/i)
        return build_clause_semantics(
          clause_type: "closing_date",
          trigger: extract_closing_trigger(clause_text),
          offset: extract_offset(clause_text),
          responsible: nil
        )
      end

      nil
    end

    def try_ai_classification(clause_text, evidence_context)
      return nil unless @ai_service

      prompt = build_classification_prompt(clause_text, evidence_context)

      begin
        chat = @ai_service.instance_variable_get(:@chat)
        response = chat.ask(prompt)
        result = JSON.parse(response.content)

        build_clause_semantics_from_ai(result)
      rescue => e
        Rails.logger.warn("AI classification failed: #{e.message}")
        nil
      end
    end

    def build_classification_prompt(clause_text, evidence_context)
      <<~PROMPT
        Classify this real estate contract clause into structured semantics.

        Clause text: #{clause_text}

        Evidence context:
        #{evidence_context.to_json}

        Return JSON with:
        {
          "clauseType": "earnest_money_delivery" | "inspection_period" | "hoa_seller_delivery" | ...,
          "trigger": "mutual_acceptance" | "closing" | "receipt_of_hoa_docs" | ...,
          "offset": { "n": 3, "unit": "business_days" | "calendar_days", "direction": "after" | "before" },
          "responsible": "buyer" | "seller" | "lender" | "agent",
          "confidence": 0.0-1.0
        }
      PROMPT
    end

    def build_clause_semantics_from_ai(ai_result)
      return nil unless ai_result.is_a?(Hash)

      {
        clause_type: ai_result["clauseType"] || ai_result[:clause_type],
        trigger: ai_result["trigger"] || ai_result[:trigger],
        offset: normalize_offset(ai_result["offset"] || ai_result[:offset]),
        responsible: ai_result["responsible"] || ai_result[:responsible],
        confidence: ai_result["confidence"] || 0.7,
        evidence: {
          source: "ai_classification",
          raw_text: ai_result["rawText"] || ai_result[:raw_text]
        }
      }
    end

    def build_clause_semantics(clause_type:, trigger:, offset:, responsible:, confidence: 0.9)
      {
        clause_type: clause_type,
        trigger: trigger,
        offset: offset,
        responsible: responsible,
        confidence: confidence,
        evidence: {
          source: "regex_pattern",
          raw_text: nil
        }
      }
    end

    def build_unknown_clause(clause_text)
      {
        clause_type: "unknown",
        trigger: nil,
        offset: nil,
        responsible: nil,
        confidence: 0.0,
        evidence: {
          source: "fallback",
          raw_text: clause_text
        }
      }
    end

    def extract_offset(clause_text)
      days_match = clause_text.match(/(\d+)\s+(business\s+)?days?/i)
      return nil unless days_match

      n = days_match[1].to_i
      unit = days_match[2] ? "business_days" : "calendar_days"

      direction = if clause_text.match?(/before|prior\s+to/i)
        "before"
      else
        "after"
      end

      { n: n, unit: unit, direction: direction }
    end

    def extract_closing_trigger(clause_text)
      if clause_text.match?(/mutual\s+acceptance/i)
        "mutual_acceptance"
      elsif clause_text.match?(/closing/i)
        "closing_date"
      else
        "mutual_acceptance"
      end
    end

    def normalize_offset(offset)
      return nil unless offset.is_a?(Hash)

      {
        n: offset["n"] || offset[:n] || 0,
        unit: offset["unit"] || offset[:unit] || "calendar_days",
        direction: offset["direction"] || offset[:direction] || "after"
      }
    end
  end
end
