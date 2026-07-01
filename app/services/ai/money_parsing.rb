module Ai
  class MoneyParsing
    STREET_SUFFIX = /\b(RD|ROAD|ST|STREET|AVE|AVENUE|BLVD|BOULEVARD|DR|DRIVE|LN|LANE|CT|COURT|PL|PLACE|WAY|CIR|CIRCLE|PKWY|PARKWAY|HWY|HIGHWAY|N|S|E|W|NE|NW|SE|SW|NORTH|SOUTH|EAST|WEST|NORTHWEST|NORTHEAST|SOUTHWEST|SOUTHEAST)\b/i

    def self.parse_currency_candidate(raw)
      return nil if raw.nil?
      s = raw.to_s.strip

      # Extract the first currency-looking token from a string
      # Improved regex: prefer formatted currency, limit to reasonable lengths
      # Match: $315,000.00 or 315,000 or $315000 or 315000 (but not concatenated numbers)
      # Also handle cases like "6.900,000.00" or "6. 900,000.00" where line number may have space (common PDF artifact)
      # Limit to max 9 digits to avoid concatenated line numbers
      # Try formatted first (with commas), then unformatted (6-9 digits max)
      # Pattern: optional line number (1-2 digits + period + optional space), optional $, then price
      m = s.match(/(?:\d{1,2}\.\s*)?\$?\s*(\d{1,3}(?:,\d{3})+|\d{6,9})(?:\.\d{2})?\b/)
      return nil unless m

      token = m[0]
      # Remove line number prefix if present (e.g., "6." or "6. " from "6.900,000.00" or "6. 900,000.00")
      token = token.sub(/^\d{1,2}\.\s*/, "")
      # Extract only the dollar portion (before the decimal point if present)
      # This handles "900,000.00" -> "900,000" -> "900000"
      dollar_part = token.split(".").first || token
      digits = dollar_part.gsub(/[^\d]/, "")
      return nil if digits.empty?

      # Reject if too many digits (likely concatenated numbers from PDF artifacts)
      # Real estate prices rarely exceed 9 digits (999,999,999)
      # This prevents matching things like "1011121314151617181920212223242526"
      if digits.length > 9
        return nil
      end

      # Additional check: if it's a long number without commas or $, it's likely concatenated
      # Require either comma formatting or $ sign for numbers 6+ digits, OR check if it looks concatenated
      if digits.length >= 6 && !token.include?(",") && !token.include?("$")
        # Reject if it looks like concatenated line numbers (sequential digits pattern)
        if looks_like_concatenated(digits)
          return nil
        end
      end

      # STRONG NEGATIVE RULE 1: Reject street-number-ish tokens (4-5 digits) unless they look like money ($ or commas)
      has_dollar = token.include?("$")
      has_commas = token.include?(",")
      if digits.length <= 5 && !has_dollar && !has_commas
        return nil
      end

      value = digits.to_i

      # STRONG NEGATIVE RULE 2: Purchase price sanity checks
      return nil if value < 10_000
      # Reject unrealistic purchase prices (over $1 billion)
      return nil if value > 1_000_000_000

      # STRONG NEGATIVE RULE 3: For values < 100k, require currency formatting ($ or comma)
      # This prevents accepting unformatted numbers that might be addresses, dates, etc.
      if value < 100_000 && !has_dollar && !has_commas
        return nil
      end

      value
    end

    def self.money_like?(text)
      return false unless text
      text.match?(/\$\s*\d/) || text.match?(/\d{1,3}(?:,\d{3})+/)
    end

    def self.street_context?(line)
      return false unless line
      line.match?(STREET_SUFFIX)
    end

    def self.looks_like_concatenated(digits)
      return false if digits.length < 6

      # Check if digits are mostly sequential (like 1011121314...)
      # This is a heuristic: if more than 50% of adjacent digit pairs are sequential, it's likely concatenated
      sequential_count = 0
      (0...digits.length - 1).each do |i|
        d1 = digits[i].to_i
        d2 = digits[i + 1].to_i
        # Check if they're sequential (next digit) or part of a pattern
        if (d2 == (d1 + 1) % 10) || (d1 == 9 && d2 == 0)
          sequential_count += 1
        end
      end

      # If more than 40% of pairs are sequential, it's likely concatenated
      sequential_count.to_f / (digits.length - 1) > 0.4
    end
  end
end
