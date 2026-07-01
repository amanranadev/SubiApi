module Ai
  class DeadlineEngine
    ANCHOR_EVENTS = [
      "mutual_acceptance",
      "closing_date",
      "receipt_of_hoa_docs",
      "receipt_of_title_commitment",
      "receipt_of_appraisal",
      "appraisal_low_notice",
      "seller_response_to_appraisal",
      "receipt_of_septic_inspection",
      "execution_of_addendum",
      "buyer_notice_to_seek_additional_inspections",
      "seller_notice_to_perform",
      "buyer_repair_request",
      "seller_response_to_repairs"
    ].freeze

    def initialize(timezone: "America/Los_Angeles", exclude_holidays: false)
      @timezone = timezone
      @exclude_holidays = exclude_holidays
      @anchor_dates = {}
    end

    def set_anchor(event_name, date)
      normalized_event = normalize_event_name(event_name)
      @anchor_dates[normalized_event] = parse_date(date)
    end

    def compute_deadline(clause_semantics)
      return nil unless clause_semantics.is_a?(Hash)

      trigger = clause_semantics[:trigger] || clause_semantics["trigger"]
      offset = clause_semantics[:offset] || clause_semantics["offset"]

      return nil unless trigger && offset

      anchor_date = resolve_anchor(trigger)
      return { resolved: false, dependencies: [ trigger ] } unless anchor_date

      n = offset[:n] || offset["n"] || 0
      unit = offset[:unit] || offset["unit"] || "calendar_days"
      direction = offset[:direction] || offset["direction"] || "after"

      computed_date = case direction
      when "after"
        compute_after(anchor_date, n, unit)
      when "before"
        compute_before(anchor_date, n, unit)
      else
        nil
      end

      if computed_date
        {
          resolved: true,
          normalized: computed_date.strftime("%m-%d-%Y"),
          anchor_date: anchor_date.strftime("%m-%d-%Y"),
          trigger: trigger,
          offset: offset
        }
      else
        { resolved: false, dependencies: [ trigger ] }
      end
    end

    def resolve_anchor(trigger_event)
      normalized = normalize_event_name(trigger_event)

      direct_match = @anchor_dates[normalized]
      return direct_match if direct_match

      ANCHOR_EVENTS.each do |anchor|
        if normalized.include?(anchor) || anchor.include?(normalized)
          return @anchor_dates[anchor]
        end
      end

      nil
    end

    def unresolved_dependencies(clause_semantics)
      trigger = clause_semantics[:trigger] || clause_semantics["trigger"]
      return [] unless trigger

      anchor = resolve_anchor(trigger)
      anchor ? [] : [ trigger ]
    end

    private

    def normalize_event_name(event)
      return nil unless event

      event.to_s.downcase
        .gsub(/[^a-z0-9\s]/, " ")
        .gsub(/\s+/, "_")
        .strip
    end

    def parse_date(date_str)
      return nil if date_str.nil?
      return date_str if date_str.is_a?(Date)

      DateCalculationService.parse_date(date_str)
    end

    def compute_after(base_date, n, unit)
      return nil unless base_date && n > 0

      case unit
      when "business_days"
        DateCalculationService.add_business_days_after(
          base_date,
          n,
          exclude_holidays: @exclude_holidays
        )
      when "calendar_days"
        result = base_date + n
        DateCalculationService.adjust_to_business_day(
          result,
          forward: true,
          exclude_holidays: @exclude_holidays
        )
      else
        base_date + n
      end
    end

    def compute_before(base_date, n, unit)
      return nil unless base_date && n > 0

      case unit
      when "business_days"
        result = base_date - n
        while !DateCalculationService.business_day?(result, exclude_holidays: @exclude_holidays)
          result -= 1
        end
        result
      when "calendar_days"
        result = base_date - n
        DateCalculationService.adjust_to_business_day(
          result,
          forward: false,
          exclude_holidays: @exclude_holidays
        )
      else
        base_date - n
      end
    end
  end
end
