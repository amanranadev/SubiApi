module Ai
  class TriggerFact
    TRIGGER_TYPES = {
      mutual_acceptance: :mutual_acceptance,
      closing: :closing,
      receipt: :receipt,
      effective_date: :effective_date,
      offer_date: :offer_date
    }.freeze

    attr_reader :type, :date, :evidence, :confidence, :scope, :source

    def initialize(type:, date:, evidence: nil, confidence: 0.8, scope: nil, source: nil)
      @type = type.to_sym
      @date = date.is_a?(Date) ? date : DateCalculationService.parse_date(date)
      @evidence = evidence || {}
      @confidence = confidence.to_f
      @scope = scope  # Optional: e.g., :form_22a for form-specific receipts
      @source = source || "unknown"  # e.g., "header_extractor", "trigger_facts_extractor"

      validate!
    end

    def valid?
      @date.is_a?(Date) && @date.year >= 1900 && @date.year <= 2099
    end

    def to_h
      {
        type: @type,
        date: @date&.strftime("%m-%d-%Y"),
        evidence: @evidence,
        confidence: @confidence,
        scope: @scope,
        source: @source
      }
    end

    def to_s
      "#{@type}:#{@date&.strftime("%m-%d-%Y")} (#{(@confidence * 100).round}%)"
    end

    private

    def validate!
      unless TRIGGER_TYPES.values.include?(@type)
        raise ArgumentError, "Invalid trigger type: #{@type}. Must be one of: #{TRIGGER_TYPES.values.join(', ')}"
      end

      unless @date.is_a?(Date)
        raise ArgumentError, "Invalid date: #{@date.inspect}. Must be a Date object or parseable date string."
      end

      unless @confidence.between?(0.0, 1.0)
        raise ArgumentError, "Confidence must be between 0.0 and 1.0, got: #{@confidence}"
      end
    end
  end
end
