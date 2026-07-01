require "csv"
require "date"

module Tasks
  module Support
    class GroundTruthCsvParser
      def load_csv_files(directory_path)
        # Match CSV files with pattern Contingency_Timeline(...).csv
        csv_pattern = File.join(directory_path, "Contingency_Timeline*.csv")
        Dir.glob(csv_pattern)
      end

      def pair_csv_with_pdf(pdf_path, csv_files)
        pdf_name = File.basename(pdf_path, ".pdf")
        pdf_address = extract_address_from_filename(pdf_name)

        csv_files.find do |csv_path|
          csv_name = File.basename(csv_path, ".csv")
          csv_address = extract_address_from_csv_filename(csv_name)
          addresses_match?(pdf_address, csv_address)
        end
      end

      def parse_csv(csv_path)
        return [] unless File.exist?(csv_path)

        entries = []

        begin
          # Read file content and clean encoding issues
          content = File.read(csv_path, encoding: "BINARY")
          # Convert to UTF-8, replacing invalid sequences with empty string
          content = content.encode("UTF-8", "UTF-8", invalid: :replace, undef: :replace, replace: "")
          # Clean up any replacement characters that might cause issues
          content = content.gsub(/\uFFFD/, "")
          # Remove any null bytes that might cause issues
          content = content.gsub(/\x00/, "")

          CSV.parse(content, headers: true, liberal_parsing: true) do |row|
            begin
              entry = normalize_ground_truth_entry(row)
              entries << entry if entry
            rescue => e
              Rails.logger.warn("GroundTruthCsvParser: Error normalizing CSV row: #{e.message}")
              next
            end
          end
        rescue CSV::MalformedCSVError => e
          Rails.logger.warn("GroundTruthCsvParser: Malformed CSV, trying with different options: #{e.message}")
          # Try with more lenient parsing
          content = File.read(csv_path, encoding: "BINARY")
          content = content.encode("UTF-8", "UTF-8", invalid: :replace, undef: :replace, replace: "")
          content = content.gsub(/\uFFFD/, "").gsub(/\x00/, "")

          CSV.parse(content, headers: true, liberal_parsing: true, quote_char: '"', col_sep: ",") do |row|
            begin
              entry = normalize_ground_truth_entry(row)
              entries << entry if entry
            rescue => e
              Rails.logger.warn("GroundTruthCsvParser: Error normalizing CSV row (retry): #{e.message}")
              next
            end
          end
        rescue => e
          Rails.logger.error("GroundTruthCsvParser: Failed to parse CSV #{csv_path}: #{e.message}")
          Rails.logger.error(e.backtrace.first(5).join("\n"))
          return []
        end

        entries
      end

      private

      def normalize_ground_truth_entry(row)
        # Handle encoding issues in row values
        contingency = clean_string(row["Contingency"])
        return nil if contingency.nil? || contingency.empty?

        form_reference = clean_string(row["Form Reference"]) || ""
        timeframe_str = clean_string(row["Timeframe (Days)"]) || ""
        start_trigger = clean_string(row["Start Trigger"]) || ""
        calculated_deadline_str = clean_string(row["Calculated Deadline"]) || ""
        notes = clean_string(row["Notes"]) || ""

        # Parse timeframe days
        timeframe_days = parse_timeframe_days(timeframe_str)

        # Parse calculated deadline
        calculated_deadline = parse_date(calculated_deadline_str) if calculated_deadline_str.present?

        # Detect if this is a child task
        is_child_task = contingency.downcase.include?("child") || contingency.downcase.include?("- child")

        {
          contingency: contingency,
          form_reference: form_reference,
          timeframe_days: timeframe_days,
          start_trigger: start_trigger,
          calculated_deadline: calculated_deadline,
          notes: notes,
          is_child_task: is_child_task
        }
      end

      def parse_timeframe_days(timeframe_str)
        return nil if timeframe_str.nil? || timeframe_str.empty?

        # Extract number from strings like "3 days", "5 Days", "10days", "N/A"
        match = timeframe_str.match(/(\d+)/)
        return nil unless match

        match[1].to_i
      end

      def parse_date(date_str)
        return nil if date_str.nil? || date_str.strip.empty?

        date_str = date_str.strip

        # Try M/D/YYYY format (CSV format)
        if date_str.match?(/^\d{1,2}\/\d{1,2}\/\d{4}$/)
          parts = date_str.split("/")
          month = parts[0].to_i
          day = parts[1].to_i
          year = parts[2].to_i

          begin
            Date.new(year, month, day)
          rescue ArgumentError
            nil
          end
        # Try M-D-YYYY format
        elsif date_str.match?(/^\d{1,2}-\d{1,2}-\d{4}$/)
          parts = date_str.split("-")
          month = parts[0].to_i
          day = parts[1].to_i
          year = parts[2].to_i

          begin
            Date.new(year, month, day)
          rescue ArgumentError
            nil
          end
        # Try standard Date.parse
        else
          begin
            Date.parse(date_str)
          rescue ArgumentError
            nil
          end
        end
      end

      def extract_address_from_filename(filename)
        # Extract address from filenames like:
        # "121 5th St Alley, Mutual Acceptance.pdf"
        # "2442_Canyon_Hills_-_Counter_(1).pdf" (with underscores)
        # "2442 Canyon Hills Dr - Counter (1).pdf"
        # "34353 S Nason Rd.pdf"

        # Remove common suffixes
        cleaned = filename
          .gsub(/,\s*Mutual Acceptance/i, "")
          .gsub(/,\s*Mutual/i, "")
          .gsub(/\s*-\s*Counter.*/i, "")
          .gsub(/\s*-\s*Offer.*/i, "")
          .gsub(/\s*\(.*\)/, "")
          .gsub(/_/, " ")  # Replace underscores with spaces for matching
          .gsub(/\bCounter\b/i, "")  # Remove standalone "Counter" word
          .gsub(/\s*-\s*$/, "")  # Remove trailing dash
          .gsub(/\s+/, " ")  # Normalize whitespace
          .strip

        cleaned
      end

      def extract_address_from_csv_filename(filename)
        # Extract address from CSV filenames like:
        # "Contingency_Timeline(121 5th St Alley).csv"
        # "Contingency_Timeline(2442 Canyon Hills Dr).csv"

        match = filename.match(/Contingency_Timeline\((.+)\)/i)
        return nil unless match

        match[1].strip
      end

    def addresses_match?(pdf_address, csv_address)
      return false if pdf_address.nil? || csv_address.nil?

      # Normalize addresses for comparison with stronger normalization
      pdf_normalized = normalize_address(pdf_address)
      csv_normalized = normalize_address(csv_address)

      # Calculate confidence score
      confidence = calculate_address_match_confidence(pdf_normalized, csv_normalized)

      # Only match if confidence is above threshold (0.6)
      confidence >= 0.6
    end

    def normalize_address(address)
      # Stronger address normalization:
      # 1. Parse street number + street name + city
      # 2. Ignore unit/suite
      # 3. Normalize street type abbreviations
      normalized = address
        .downcase
        .gsub(/\s*(unit|suite|apt|apartment|#)\s*\w+\s*/i, " ")  # Remove unit/suite
        .gsub(/\b(rd|road)\b/i, "road")  # Normalize "RD/Road"
        .gsub(/\b(st|street)\b/i, "street")  # Normalize "ST/Street"
        .gsub(/\b(dr|drive)\b/i, "drive")  # Normalize "DR/Drive"
        .gsub(/\b(ave|avenue)\b/i, "avenue")  # Normalize "AVE/Avenue"
        .gsub(/\b(blvd|boulevard)\b/i, "boulevard")  # Normalize "BLVD/Boulevard"
        .gsub(/\b(ln|lane)\b/i, "lane")  # Normalize "LN/Lane"
        .gsub(/\b(ct|court)\b/i, "court")  # Normalize "CT/Court"
        .gsub(/\b(pl|place)\b/i, "place")  # Normalize "PL/Place"
        .gsub(/[^a-z0-9\s]/, " ")  # Remove special characters
        .gsub(/\s+/, " ")  # Normalize whitespace
        .strip

      normalized
    end

    def calculate_address_match_confidence(pdf_normalized, csv_normalized)
      return 0.0 if pdf_normalized.empty? || csv_normalized.empty?

      # Exact match
      return 1.0 if pdf_normalized == csv_normalized

      # One contains the other (high confidence)
      if pdf_normalized.include?(csv_normalized) || csv_normalized.include?(pdf_normalized)
        # Calculate overlap ratio for better scoring
        shorter = [ pdf_normalized.length, csv_normalized.length ].min
        longer = [ pdf_normalized.length, csv_normalized.length ].max
        overlap_ratio = shorter.to_f / longer
        return 0.7 + (overlap_ratio * 0.2)  # 0.7-0.9 range
      end

      # Word overlap
      pdf_words = pdf_normalized.split(/\s+/).reject { |w| w.length < 2 }
      csv_words = csv_normalized.split(/\s+/).reject { |w| w.length < 2 }

      return 0.0 if pdf_words.empty? || csv_words.empty?

      common_words = pdf_words & csv_words
      overlap_ratio = common_words.length.to_f / [ pdf_words.length, csv_words.length ].max

      # If significant word overlap, return moderate confidence
      overlap_ratio * 0.6  # 0.0-0.6 range
    end

      def clean_string(value)
        return nil if value.nil?

        # Convert to string and clean encoding issues
        str = value.to_s
        # Remove invalid UTF-8 sequences
        str = str.encode("UTF-8", "UTF-8", invalid: :replace, undef: :replace, replace: "")
        # Remove replacement characters
        str = str.gsub(/\uFFFD/, "")
        # Strip whitespace
        str.strip
      rescue => e
        Rails.logger.warn("GroundTruthCsvParser: Error cleaning string: #{e.message}")
        value.to_s.strip rescue ""
      end
    end
  end
end
