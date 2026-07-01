require "json"

class TextCanonicalizer
  # Common contract words that often get split mid-word in PDF extraction
  CONTRACT_WORDS = %w[
    within contingency earnest application verification inspection delivery
    mutual acceptance closing waived notice perform seller buyer agreement
    information period expiration possession optional clauses insurance
    utilities financing title addendum residential purchase sale
    escrow escrowofficer brokerage broker listing mls individual company
  ].freeze

  def self.canonicalize(text)
    return "" if text.nil?

    # 0) Unwrap JSON wrapper format (test_3.txt / test_4.txt)
    # Expected shape: { "rawFile": "...", "content": { "<uuid>": "....actual contract text...." } }
    begin
      if text.lstrip.start_with?("{") && text.include?('"content"')
        parsed = JSON.parse(text)
        if parsed.is_a?(Hash) && parsed["content"].is_a?(Hash)
          v = parsed["content"].values.find { |x| x.is_a?(String) && x.length > 1000 }
          if v
            text = v
            Rails.logger.info("TextCanonicalizer: Unwrapped JSON wrapper, extracted content (#{text.length} chars)")
          end
        end
      end
    rescue JSON::ParserError
      # ignore - treat as plain text
    end

    # PDF/OCR extraction often yields invalid UTF-8 byte sequences.
    # Without this, regex/gsub can raise `ArgumentError: invalid byte sequence in UTF-8`
    # which effectively drops downstream extraction (dates + metadata).
    t = text.to_s.dup
    t.force_encoding("UTF-8")
    unless t.valid_encoding?
      t = t.encode("UTF-8", invalid: :replace, undef: :replace, replace: " ")
    end

    stats = { midword_splits_fixed: 0, suspicious_tokens: [] }

    # 1) Remove PDF artifact tokens like (cid:3), (cid:123), etc.
    t.gsub!(/\(cid:\d+\)/i, "")

    # 2) CRITICAL: Repair mid-word splits (e.g., "wi thin" -> "within")
    #    This is a common PDF extraction issue that breaks all regex patterns
    CONTRACT_WORDS.each do |word|
      # Simpler/safer mid-word split fixer
      # "wi thin", "wi\nthin", "wi  thin" all become "within"
      # Explicitly match spaces, tabs, or newlines between characters
      pattern = word.chars.join("[ \\t\\n]+")
      if t.match?(/#{pattern}/i)
        t.gsub!(/#{pattern}/i, word)
        stats[:midword_splits_fixed] += 1
      end
    end

    # 3) Handle spaced digits with underscores: "2_1_______" -> "21"
    #    Pattern: digit(s) followed by underscores, then more digits
    t.gsub!(/(\d+)_+(\d+)/, '\1\2')

    # 4) Handle single digits with trailing underscores: "__3____" -> "3"
    #    But preserve long underline runs (6+ underscores) as fill-in blanks
    t.gsub!(/(?<!\d)(\d)_+(?!\d)/, '\1')
    t.gsub!(/(?<!\d)_+(\d)(?!\d)/, '\1')

    # 5) Remove underscore runs that occur BETWEEN word characters (letters/digits)
    #    "N__o_v" -> "Nov", "1_1_/5_/_2_0_2_5" -> "11/5/2025"
    t.gsub!(/(?<=\p{Alnum})_+(?=\p{Alnum})/u, "")

    # 6) Remove underscores between word characters and common separators
    t.gsub!(/(?<=\p{Alnum})_+(?=[\s\/\-])/u, "")
    t.gsub!(/(?<=[\s\/\-])_+(?=\p{Alnum})/u, "")

    # 7) Normalize blank fields: convert long underline runs to a consistent token
    t.gsub!(/_{10,}/, "_____")

    # 8) Collapse weird spacing that happens after underscore removal
    #    Also handle OCR-specific spacing issues (OCR often has excessive line breaks)
    t.gsub!(/[ \t]+\n/, "\n")
    t.gsub!(/\n{3,}/, "\n\n")  # Collapse excessive line breaks (common in OCR)
    t.gsub!(/[ \t]{2,}/, " ")

    # OCR-specific: Fix common OCR spacing issues
    # Only collapse spaces between *single-digit tokens* so we don't merge "2025 11." → "202511."
    # Examples:
    #   "2 0 2 5" -> "2025"
    #   "1 1 / 5 / 2 0 2 5" -> "11/5/2025"
    # Non-example (should NOT merge):
    #   "12/24/2025 11. Closing Date" (keep the space before 11.)
    loop do
      before = t.dup
      # Only merge single-digit tokens: \b(\d)[ \t]+(?=\d\b)
      # This matches a single digit followed by spaces/tabs, followed by another single digit at word boundary
      t.gsub!(/\b(\d)[ \t]+(?=\d\b)/, '\1')
      break if t == before
    end

    # But preserve spaces around separators: "11 / 5 / 2025" -> "11/5/2025"
    # IMPORTANT: do NOT cross newlines; PDF extraction is line-sensitive
    t.gsub!(/(\d)[ \t]*\/[ \t]*(\d)/, '\1/\2')
    t.gsub!(/(\d)[ \t]*-[ \t]*(\d)/, '\1-\2')

    # Fix spaces in years that are already partially merged: "11/5/202 5" -> "11/5/2025"
    # This handles cases where the year got split but we still have a date separator
    t.gsub!(/(\d{1,2}[\/\-]\d{1,2}[\/\-]\d{2})\s+(\d{1,2})/, '\1\2')  # "11/5/202 5" -> "11/5/2025"

    # Example: "900, 000 . 00" -> "900,000.00"
    t.gsub!(/(?<=\d)\s+(?=[\d,])/, "")
    t.gsub!(/(?<=\d)\s*\.\s*(?=\d)/, ".")

    # Explicitly un-glue dates from section numbers (even if they arrive glued)
    # Fix: "12/24/202511." -> "12/24/2025 11."
    t.gsub!(/(\d{1,2}\/\d{1,2}\/\d{2,4})(?=\d{1,2}\.)/, '\1 ')
    # Also handle "12/24/202511" (rare, but happens)
    t.gsub!(/(\d{1,2}\/\d{1,2}\/\d{2,4})(?=\d{1,2}\b)/, '\1 ')
    # Also support hyphen dates if any appear
    t.gsub!(/(\d{4}-\d{2}-\d{2})(?=\d{1,2}\.)/, '\1 ')

    # Normalize smart quote failures (common in WA NWMLS forms)
    t.gsub!(/Seller9s/i, "Seller's")
    t.gsub!(/Buyer9s/i, "Buyer's")

    # 9) Normalize whitespace around "days" and trigger phrases for better regex matching
    t.gsub!(/\s+days?\s+/i, " days ")
    t.gsub!(/\s+after\s+/i, " after ")
    t.gsub!(/\s+before\s+/i, " before ")
    t.gsub!(/\s+mutual\s+acceptance/i, " mutual acceptance")

    # 10) Layout rescue mode for NWMLS PDFs
    t = apply_layout_rescue(t)

    # 11) Log stats for quality assessment
    if stats[:midword_splits_fixed] > 0 && defined?(Rails) && Rails.respond_to?(:logger) && Rails.logger
      Rails.logger.info("TextCanonicalizer: Fixed #{stats[:midword_splits_fixed]} mid-word splits")
    end

    # Debug: Log canonical text length and first 60 chars to verify unwrapping
    if defined?(Rails) && Rails.respond_to?(:logger) && Rails.logger
      Rails.logger.info("TextCanonicalizer: Canonical text length=#{t.length} head=#{t[0, 60].inspect}")
    end

    t
  end

  def self.apply_layout_rescue(text)
    t = text.dup

    # 10.1) Rejoin split date tokens with better normalization
    # Handle cases like "11 / 06 / 2025" -> "11/06/2025"
    # Also handle "11-06-2025" with spaces
    # Note: In character class, hyphen must be at start/end or escaped
    t.gsub!(/(\d{1,2})\s*[-\/]\s*(\d{1,2})\s*[-\/]\s*(\d{2,4})/, '\1/\2/\3')

    # 10.2) Normalize month/day ambiguity: treat as MDY for WA forms
    # If we see "11/06/25", ensure it's treated as MDY (not DMY)
    # This is already handled by DateCalculationService, but we ensure consistent format
    t.gsub!(/(\d{1,2})\/(\d{1,2})\/(\d{2})$/) do |match|
      month, day, year = $1, $2, $3
      # If year is 2 digits, expand to 4 (assume 2000s)
      year = "20#{year}" if year.length == 2
      "#{month}/#{day}/#{year}"
    end

    # 10.3) Insert synthetic line breaks around known labels when they run together
    # This handles cases like "Mutual Acceptance: 11-06-2025 Closing: 01-16-2026" (no line breaks)
    known_labels = [
      "Mutual Acceptance",
      "Closing Date",
      "Closing",
      "Earnest Money",
      "Financing",
      "Inspection",
      "Title Review",
      "Information Verification"
    ]

    known_labels.each do |label|
      # Insert line break before label if it's not already on a new line
      # Pattern: non-newline char followed by label (case insensitive)
      t.gsub!(/([^\n])(#{Regexp.escape(label)}[:\s]*)/i, "\\1\n\\2")
      # Insert line break after label if followed by date without newline
      t.gsub!(/(#{Regexp.escape(label)}[:\s]*)(\d{1,2}[-\/]\d{1,2}[-\/]\d{2,4})([^\n])/i, "\\1\\2\n\\3")
    end

    # 10.4) Detect "column bleed": if patterns like \d+\s+days followed by unrelated labels
    # Segment by label anchors to prevent cross-column contamination
    # Pattern: number + "days" followed by unrelated text, then another label
    # This is a heuristic - if we see "3 days SomeUnrelatedText Closing Date", insert break
    t.gsub!(/(\d+\s+days?)\s+([A-Z][a-z]+(?:\s+[A-Z][a-z]+)*)\s+(Mutual Acceptance|Closing Date|Earnest Money|Financing|Inspection|Title Review)/i) do |match|
      days_part = $1
      middle_text = $2
      label = $3

      # If middle text is long (>10 chars) and doesn't contain common contract words, it's likely column bleed
      if middle_text.length > 10 && !middle_text.match?(/(days|after|before|within|mutual|acceptance|closing)/i)
        "#{days_part}\n#{label}"
      else
        match
      end
    end

    # 10.5) Handle interleaved columns: left column day counts, right column labels
    # Pattern: number + "days" on one line, then unrelated label on next line
    # This is tricky - we'll use a conservative approach: if we see a pattern like
    # "3 days\n\nSomeOtherLabel" where SomeOtherLabel is a known label, keep them separate
    # (This is already handled by the line break insertion above)

    # 10.6) Fix dates that got split across lines in column layouts
    # Pattern: "11/" on one line, "06/2025" on next line
    t.gsub!(/(\d{1,2}\/)\s*\n\s*(\d{1,2}\/\d{2,4})/, '\1\2')

    t
  end
end
