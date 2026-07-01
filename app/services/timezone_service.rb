class TimezoneService
  def self.timezone_for_location(county: nil, city_state: nil, address: nil, state: nil)
    state_code = extract_state_code(county, city_state, address, state)

    return "America/Los_Angeles" if state_code.nil?

    case state_code.upcase
    when "WA", "OR", "CA", "NV"
      "America/Los_Angeles"
    when "MT", "ID", "WY", "UT", "CO", "NM", "AZ"
      "America/Denver"
    when "ND", "SD", "NE", "KS", "OK", "TX", "MN", "IA", "MO", "AR", "LA", "WI", "IL", "MS", "MI", "IN", "KY", "TN", "AL"
      "America/Chicago"
    when "ME", "NH", "VT", "MA", "RI", "CT", "NY", "NJ", "PA", "DE", "MD", "DC", "VA", "WV", "OH", "NC", "SC", "GA", "FL"
      "America/New_York"
    when "AK"
      "America/Anchorage"
    when "HI"
      "Pacific/Honolulu"
    else
      "America/Los_Angeles"
    end
  end

  def self.extract_state_code(county, city_state, address, state)
    return state if state.present?

    state_pattern = /\b([A-Z]{2})\s+\d{5}\b/

    [ address, city_state, county ].each do |text|
      next if text.nil? || text.strip.empty?

      match = text.match(state_pattern)
      return match[1] if match
    end

    nil
  end
end
