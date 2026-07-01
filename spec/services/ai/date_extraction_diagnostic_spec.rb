require 'rails_helper'
require 'csv'
require 'date'
require 'json'
require 'fileutils'
require 'stringio'

# DIAGNOSTIC TEST - For local debugging only
# This test is excluded from normal test runs. To run it explicitly:
#
#   # Use VCR cassette (cached responses, no API costs):
#   rspec spec/services/ai/date_extraction_diagnostic_spec.rb --tag diagnostic
#
#   # Use real API calls (will incur costs, requires API quota):
#   USE_REAL_AI=true rspec spec/services/ai/date_extraction_diagnostic_spec.rb --tag diagnostic
#
# NOTE: This test now uses the NEW EVIDENCE-BASED ARCHITECTURE by default.
# The new architecture uses less AI (mostly for clause classification fallback),
# so it may work even with old VCR cassettes, but results may differ.
# To test the old architecture, set 'use_evidence_based_processing' => false in metadata.
RSpec.describe 'Date Extraction Diagnostic Test', type: :service, diagnostic: true do
  let(:test_pdf_path) { Rails.root.join('ai-files', 'test_3.pdf') }
  let(:csv_path) { Rails.root.join('ai-files', 'NWMLS_ Standard Contingency Timeline - For Test 3.csv') }
  let(:extraction_service) { DocumentExtractionService.new }

  before do
    skip 'Test PDF or CSV file not found' unless File.exist?(test_pdf_path) && File.exist?(csv_path)

    # Check if OpenAI API key is available
    api_key = Rails.application.credentials.dig(:openai, :api_key) || ENV['OPENAI_API_KEY']
    skip 'OpenAI API key not configured. Set OPENAI_API_KEY environment variable or configure in Rails credentials.' unless api_key

    # Stub Rails logger to reduce noise during tests
    allow(Rails.logger).to receive(:info)
    allow(Rails.logger).to receive(:error)
    allow(Rails.logger).to receive(:warn)
    allow(Rails.logger).to receive(:debug)
  end

  describe 'extracting and analyzing test PDF', diagnostic: true do
    let(:ai_service) { Ai::AiService.new }
    let(:output_file) { Rails.root.join('tmp', 'test_3_results.txt') }

    # Store results in instance variables so they're available in after block
    attr_accessor :test_analysis_result, :test_comparison_result, :test_extraction_result

    before do
      FileUtils.mkdir_p(Rails.root.join('tmp'))
    end

    after do
      # Always try to save results, even if test fails
      if test_analysis_result
        begin
          save_test_results_to_file(
            test_analysis_result,
            test_comparison_result,
            test_extraction_result
          )
        rescue => e
          puts "\n⚠️  WARNING: Failed to save test results in after block: #{e.message}"
        end
      end
    end

    it 'extracts dates correctly and compares with expected dates from CSV', diagnostic: true do
      # Configure whether to use real API calls or VCR
      # Set USE_REAL_AI=true to make real API calls (will incur costs)
      # Otherwise, uses VCR cassette for cached responses
      use_real_ai = ENV['USE_REAL_AI'] == 'true'

      if use_real_ai
        # DISABLE VCR to use real API calls for local testing
        VCR.turned_off do
          WebMock.allow_net_connect!
          run_test_with_real_ai
        end
      else
        # Use VCR cassette for cached responses (default)
        VCR.use_cassette('ai/date_extraction_diagnostic_test_3', record: :new_episodes, match_requests_on: [ :method, :uri ]) do
          run_test_with_vcr
        end
      end
    end

    def run_test_with_real_ai
      # Step 1: Extract text from PDF
      puts "\n" + "="*80
      puts "=== Step 1: Extracting text from PDF ==="
      puts "="*80
      pdf_file = File.open(test_pdf_path, 'rb')
      extraction_result = extraction_service.extract_text(pdf_file)
      pdf_file.close

      expect(extraction_result[:text]).to be_present, "Failed to extract text from PDF"
      puts "✓ Extracted #{extraction_result[:text].length} characters from PDF"
      puts "  First 200 chars: #{extraction_result[:text][0..200]}..."

      # Step 2: Analyze text with AI service
      puts "\n" + "="*80
      puts "=== Step 2: Analyzing text with AI service (REAL API CALLS) ==="
      puts "=== Using NEW EVIDENCE-BASED ARCHITECTURE ==="
      puts "="*80
      puts "⚠️  Making REAL API calls to OpenAI - this will incur API costs"
      puts "   This may take 30-60 seconds..."
      puts "   Using evidence-based two-pass processing (facts → deadlines)"
      puts "   Starting in 3 seconds..."
      sleep(3)

      metadata = {
        'transaction_category' => 'PSA',
        'use_evidence_based_processing' => true
      }

      start_time = Time.now
      analysis_result = ai_service.analyze_text_content(extraction_result[:text], metadata)
      end_time = Time.now
      duration = (end_time - start_time).round(2)

      puts "✓ AI analysis completed in #{duration} seconds"
      puts "\n📊 NEW ARCHITECTURE FEATURES:"
      puts "   - Evidence-first extraction (deterministic)"
      puts "   - Two-pass processing (facts → deadlines)"
      puts "   - Washington state knowledge pack"
      puts "   - Confidence scores and audit trails"
      puts "   - Location finding with 3-tier evidence model (page + quote + bounding boxes)"
      if analysis_result["metadata"] && analysis_result["metadata"]["extracted_facts"]
        puts "   - Extracted #{analysis_result["metadata"]["extracted_facts"].length} facts"
        facts_with_evidence = analysis_result["metadata"]["extracted_facts"].select { |f| f[:evidence]&.any? || f["evidence"]&.any? }
        puts "   - #{facts_with_evidence.length} facts have evidence anchors attached"
      end
      puts "\n⚠️  NOTE: Post-processing will compute missing normalized dates automatically"
      puts "   This ensures all dates are filled even if AI didn't compute them"

      continue_with_test(extraction_result, analysis_result)
    end

    def run_test_with_vcr
      # Step 1: Extract text from PDF
      puts "\n" + "="*80
      puts "=== Step 1: Extracting text from PDF ==="
      puts "="*80
      pdf_file = File.open(test_pdf_path, 'rb')
      extraction_result = extraction_service.extract_text(pdf_file)
      pdf_file.close

      expect(extraction_result[:text]).to be_present, "Failed to extract text from PDF"
      puts "✓ Extracted #{extraction_result[:text].length} characters from PDF"
      puts "  First 200 chars: #{extraction_result[:text][0..200]}..."

      # Step 2: Analyze text with AI service
      puts "\n" + "="*80
      puts "=== Step 2: Analyzing text with AI service (VCR CASSETTE) ==="
      puts "=== Using NEW EVIDENCE-BASED ARCHITECTURE ==="
      puts "="*80
      if File.exist?(Rails.root.join('spec', 'fixtures', 'vcr_cassettes', 'ai', 'date_extraction_diagnostic_test_3.yml'))
        puts "Using existing VCR cassette for consistent testing..."
        puts "⚠️  NOTE: VCR cassette was recorded with OLD architecture"
        puts "   To test new architecture, delete the cassette or set USE_REAL_AI=true"
      else
        puts "⚠️  Recording NEW VCR cassette - making real API calls to OpenAI"
        puts "   This may take 30-60 seconds and may incur API costs"
        puts "   Using evidence-based two-pass processing (facts → deadlines)"
        puts "   Starting in 3 seconds..."
        sleep(3)
      end

      metadata = {
        'transaction_category' => 'PSA',
        'use_evidence_based_processing' => true
      }

      start_time = Time.now
      analysis_result = ai_service.analyze_text_content(extraction_result[:text], metadata)
      end_time = Time.now
      duration = (end_time - start_time).round(2)

      puts "✓ AI analysis completed in #{duration} seconds"
      if !File.exist?(Rails.root.join('spec', 'fixtures', 'vcr_cassettes', 'ai', 'date_extraction_diagnostic_test_3.yml'))
        puts "✓ New VCR cassette recorded - future runs will use cached responses"
        puts "⚠️  WARNING: This cassette was recorded with NEW architecture"
        puts "   Delete it and re-run to test OLD architecture for comparison"
      end
      puts "\n📊 NEW ARCHITECTURE FEATURES:"
      puts "   - Evidence-first extraction (deterministic)"
      puts "   - Two-pass processing (facts → deadlines)"
      puts "   - Washington state knowledge pack"
      puts "   - Confidence scores and audit trails"
      puts "   - Location finding with 3-tier evidence model (page + quote + bounding boxes)"
      if analysis_result["metadata"] && analysis_result["metadata"]["extracted_facts"]
        puts "   - Extracted #{analysis_result["metadata"]["extracted_facts"].length} facts"
        facts_with_evidence = analysis_result["metadata"]["extracted_facts"].select { |f| f[:evidence]&.any? || f["evidence"]&.any? }
        puts "   - #{facts_with_evidence.length} facts have evidence anchors attached"
      end
      puts "\n⚠️  NOTE: Post-processing will compute missing normalized dates automatically"
      puts "   This ensures all dates are filled even if AI didn't compute them"

      continue_with_test(extraction_result, analysis_result)
    end

    def continue_with_test(extraction_result, analysis_result)
      # Store results in instance variables for after block
      self.test_extraction_result = extraction_result
      self.test_analysis_result = analysis_result

      expect(analysis_result).to be_present, "AI analysis failed"
        puts "✓ AI analysis completed"

        # Validate new architecture features
        if analysis_result["metadata"] && analysis_result["metadata"]["processing_method"] == "evidence_based_two_pass"
          puts "\n✓ NEW ARCHITECTURE DETECTED:"
          puts "   - Processing method: #{analysis_result["metadata"]["processing_method"]}"
          if analysis_result["metadata"]["extracted_facts"]
            puts "   - Extracted facts: #{analysis_result["metadata"]["extracted_facts"].length}"
            facts_with_evidence = analysis_result["metadata"]["extracted_facts"].select { |f| f[:evidence]&.any? || f["evidence"]&.any? }
            puts "   - Facts with evidence anchors: #{facts_with_evidence.length}"
            puts "   - Sample facts:"
            analysis_result["metadata"]["extracted_facts"].first(5).each do |fact|
              fact_hash = fact.is_a?(Hash) ? fact : fact.to_h
              evidence_count = (fact_hash[:evidence] || fact_hash["evidence"] || []).length
              puts "     • #{fact_hash[:field_label] || fact_hash["field_label"]}: #{fact_hash[:value] || fact_hash["value"]} (confidence: #{fact_hash[:confidence] || fact_hash["confidence"]}, source: #{fact_hash[:source] || fact_hash["source"]}, evidence: #{evidence_count})"
              if evidence_count > 0
                evidence = fact_hash[:evidence] || fact_hash["evidence"]
                evidence.first(1).each do |anchor|
                  anchor_hash = anchor.is_a?(Hash) ? anchor : anchor.to_h
                  tier = if anchor_hash[:rects]&.any? || anchor_hash["rects"]&.any?
                    "Tier A (with bounding boxes)"
                  elsif anchor_hash[:page] || anchor_hash["page"]
                    "Tier B (page + quote)"
                  else
                    "Tier C (anchor_id)"
                  end
                  puts "       └─ Evidence: #{tier}, page: #{anchor_hash[:page] || anchor_hash["page"] || "N/A"}, quote: #{(anchor_hash[:quote] || anchor_hash["quote"] || "")[0..50]}"
                end
              end
            end
          end
          if analysis_result["metadata"]["confidence_scores"]
            puts "   - Confidence scores tracked for #{analysis_result["metadata"]["confidence_scores"].keys.length} fields"
          end
        else
          puts "\n⚠️  WARNING: Not using new architecture - check metadata flag"
        end

        # Save the full analysis result for inspection
        puts "\n=== Full Analysis Result (saved to tmp/test_3_analysis.json) ==="
        FileUtils.mkdir_p(Rails.root.join('tmp'))
        File.write(Rails.root.join('tmp', 'test_3_analysis.json'), JSON.pretty_generate(analysis_result))
        puts "✓ Saved full analysis result to tmp/test_3_analysis.json"

        # Show evidence/location finding summary
        if analysis_result["metadata"] && analysis_result["metadata"]["extracted_facts"]
          facts_with_evidence = analysis_result["metadata"]["extracted_facts"].select { |f| f[:evidence]&.any? || f["evidence"]&.any? }
          if facts_with_evidence.any?
            puts "\n=== Location Finding / Evidence Anchors Summary ==="
            puts "Total facts with evidence: #{facts_with_evidence.length}"
            tier_a_count = 0
            tier_b_count = 0
            tier_c_count = 0
            facts_with_evidence.each do |fact|
              evidence = fact[:evidence] || fact["evidence"] || []
              evidence.each do |anchor|
                anchor_hash = anchor.is_a?(Hash) ? anchor : anchor.to_h
                if anchor_hash[:rects]&.any? || anchor_hash["rects"]&.any?
                  tier_a_count += 1
                elsif anchor_hash[:page] || anchor_hash["page"]
                  tier_b_count += 1
                else
                  tier_c_count += 1
                end
              end
            end
            puts "  Tier A (with bounding boxes): #{tier_a_count}"
            puts "  Tier B (page + quote + context): #{tier_b_count}"
            puts "  Tier C (anchor_id fallback): #{tier_c_count}"
            puts "\n  Evidence anchors enable frontend to:"
            puts "    - Jump to exact page in PDF viewer"
            puts "    - Highlight text quotes on the page"
            puts "    - Show bounding boxes for precise highlighting (when available)"
            puts "    - Display context before/after the quote"
          end
        end

        # Show key extracted information
        puts "\n=== AI Extracted Key Information ==="
        puts "pendDate: #{analysis_result['pendDate']}"
        puts "closeDate: #{analysis_result['closeDate']}"
        puts "address: #{analysis_result['address']}"
        puts "county: #{analysis_result['county']}"
        puts "cityState: #{analysis_result['cityState']}"
        puts "parcelNumber: #{analysis_result['parcelNumber']}"
        puts "amount/listingPrice: #{analysis_result['amount'] || analysis_result['listingPrice']}"
        puts "earnestMoney: #{analysis_result['earnestMoney']}"
        puts "titleCo: #{analysis_result['titleCo']}"
        puts "closingAgent: #{analysis_result['closingAgent']}"
        puts "escrowOfficer: #{analysis_result['escrowOfficer']}"
        puts "agentName: #{analysis_result['agentName']}"
        puts "fb (brokerage): #{analysis_result['fb']}"
        puts "brokerMintEmail: #{analysis_result['brokerMintEmail']}"
        puts "officeMlsNumber: #{analysis_result['officeMlsNumber']}"
        puts "itemsThatStay: #{analysis_result['itemsThatStay']}"
        puts "Forms found: #{analysis_result['forms']&.length || 0}"
        puts "Date clauses found: #{analysis_result['dateClauses']&.length || 0}"

        # Show all date clauses that AI found
        puts "\n=== AI Extracted Date Clauses ==="
        date_clauses = analysis_result['dateClauses'] || []
        date_clauses.each_with_index do |clause, idx|
          puts "\n  Date Clause #{idx + 1}:"
          puts "    ID: #{clause['id']}"
          puts "    Related Field: #{clause['relatedField']}"
          puts "    Source Form: #{clause['sourceForm']}"
          puts "    Raw Text: #{clause['rawText']&.truncate(100)}"
          if clause['normalized'].present?
            puts "    Normalized: #{clause['normalized']} (AI-COMPUTED)"
          end
          if clause['conditional'].present?
            cond = clause['conditional']
            puts "    Conditional:"
            puts "      Trigger: #{cond['triggerEvent']}"
            puts "      Offset: #{cond['offsetDays']} days"
            puts "      Rule: #{cond['offsetRule']}"
            puts "      Status: #{cond['resolutionStatus']}"
            if cond['normalized'].present?
              puts "      Normalized: #{cond['normalized']} (AI-COMPUTED)"
            else
              puts "      Normalized: (NOT COMPUTED BY AI)"
            end
          end
        end

        # Show all form tasks with dates
        puts "\n=== AI Extracted Form Tasks with Dates ==="
        forms = analysis_result['forms'] || []
        forms.each do |form|
          puts "\n  Form: #{form['name']}"
          tasks = form['tasks'] || []
          tasks.each do |task|
            puts "    Task: #{task['taskName']}"
            if task['dueDate'].present?
              if task['dueDate'].is_a?(Hash)
                if task['dueDate']['normalized'].present?
                  puts "      Due Date: #{task['dueDate']['normalized']} (AI-COMPUTED)"
                else
                  puts "      Due Date: (NOT COMPUTED BY AI)"
                  puts "        Trigger: #{task['dueDate']['triggerEvent']}"
                  puts "        Offset: #{task['dueDate']['offsetDays']} days"
                  puts "        Rule: #{task['dueDate']['offsetRule']}"
                  puts "        Status: #{task['dueDate']['resolutionStatus']}"
                end
              else
                puts "      Due Date: #{task['dueDate']} (STRING)"
              end
            end
          end
        end

        # Step 3: Extract pendDate from analysis FIRST (needed for year inference)
        pend_date_str = analysis_result['pendDate']
        puts "\n" + "="*80
        puts "=== Step 3: Extracted pendDate ==="
        puts "="*80
        puts "pendDate: #{pend_date_str.inspect}"

        pend_date = nil
        if pend_date_str.nil?
          puts "⚠ WARNING: pendDate is null - cannot compute dependent dates"
          puts "  This may affect date comparisons that depend on pendDate"
        else
          pend_date = parse_date(pend_date_str)
          puts "✓ Parsed pendDate: #{pend_date}"
        end

        # Step 4: Parse expected dates from CSV (using pendDate year for yearless dates)
        puts "\n" + "="*80
        puts "=== Step 4: Parsing expected dates from CSV ==="
        puts "="*80
        # Use pendDate year if available, otherwise try to infer from extracted dates
        reference_year = pend_date&.year
        if reference_year.nil?
          # Try to get year from closeDate or other extracted dates
          close_date_str = analysis_result['closeDate']
          if close_date_str
            close_date_parsed = parse_date(close_date_str)
            reference_year = close_date_parsed&.year
          end
        end
        # Fallback to 2025 (the test contract year) if still nil
        reference_year ||= 2025
        puts "Using reference year: #{reference_year}"

        expected_dates = parse_expected_dates_from_csv(csv_path, pend_date: pend_date, reference_year: reference_year)
        puts "✓ Found #{expected_dates.length} expected dates in CSV"
        puts "\nExpected dates:"
        expected_dates.each do |key, date_str|
          puts "  - #{key}: #{date_str}"
        end

        # Step 5: Compare dates
        puts "\n" + "="*80
        puts "=== Step 5: Comparing extracted dates with expected dates ==="
        puts "="*80
        pend_date = parse_date(pend_date_str) if pend_date_str
        close_date_str = analysis_result['closeDate']
        close_date = if close_date_str.is_a?(Hash)
          parse_date(close_date_str['normalized'])
        elsif close_date_str.is_a?(String)
          parse_date(close_date_str)
        else
          nil
        end

        comparison_result = compare_dates(analysis_result, expected_dates, pend_date, close_date)

        # Store comparison result for after block
        self.test_comparison_result = comparison_result

        # Fail the test if there are mismatches or missing dates
        if comparison_result[:mismatches].any? || comparison_result[:missing].any?
          puts "\n" + "="*80
          puts "❌ TEST FAILED: Dates do not match expected values"
          puts "="*80

          failure_messages = []

          if comparison_result[:mismatches].any?
            puts "\nMismatched dates (#{comparison_result[:mismatches].length}):"
            comparison_result[:mismatches].each do |m|
              msg = "  - #{m[:key]}: Expected #{m[:expected]} (#{m[:expected_date]}), Got #{m[:extracted]} (#{m[:extracted_date]}) - #{m[:diff_days]} day(s) #{m[:direction]}"
              puts msg
              failure_messages << msg
              if m[:rule_info]
                rule = m[:rule_info]
                rule_msg = "    Rule: #{rule[:trigger_event]} + #{rule[:offset_days]} days (Rule #{rule[:offset_rule]})"
                puts rule_msg
                failure_messages << rule_msg
                if rule[:base_date]
                  base_msg = "    Base date: #{rule[:base_date]}"
                  puts base_msg
                  failure_messages << base_msg
                end
              end
              if m[:ai_computed] == false
                ai_msg = "    ⚠ NOTE: This date was computed by the test, not by AI. AI may not have computed this date."
                puts ai_msg
                failure_messages << ai_msg
              end
            end
          end

          if comparison_result[:missing].any?
            puts "\nMissing dates (#{comparison_result[:missing].length}):"
            comparison_result[:missing].each do |m|
              msg = "  - #{m[:key]}: Expected #{m[:expected]} (#{m[:expected_date]})"
              puts msg
              failure_messages << msg
            end
          end

          # Create detailed failure message
          failure_summary = []
          failure_summary << "Found #{comparison_result[:mismatches].length} date mismatch(es)" if comparison_result[:mismatches].any?
          failure_summary << "Found #{comparison_result[:missing].length} missing date(s)" if comparison_result[:missing].any?

          full_message = failure_summary.join(" and ") + ":\n" + failure_messages.join("\n")

          expect(comparison_result[:mismatches]).to be_empty, full_message
          expect(comparison_result[:missing]).to be_empty, full_message
        else
          puts "\n" + "="*80
          puts "✅ ALL DATES MATCH!"
          puts "="*80
        end

        # Step 6: Check timezone handling
        puts "\n" + "="*80
        puts "=== Step 6: Checking timezone information ==="
        puts "="*80
        check_timezone_handling(analysis_result)

        # Step 7: Detailed form and date clause inspection
        puts "\n" + "="*80
        puts "=== Step 7: Detailed Form and Date Clause Inspection ==="
        puts "="*80
        inspect_forms_and_date_clauses(analysis_result)

        # Step 8: Save results to file (always run, even if test fails)
        begin
          save_test_results_to_file(analysis_result, comparison_result, extraction_result)
        rescue => e
          puts "\n⚠️  WARNING: Failed to save test results to file: #{e.message}"
          puts "   Error: #{e.class}: #{e.message}"
          puts "   Backtrace: #{e.backtrace.first(3).join("\n   ")}"
        end
    end
  end

  private

  def parse_expected_dates_from_csv(csv_path, pend_date: nil, reference_year: nil)
    expected_dates = {}
    CSV.foreach(csv_path, headers: true) do |row|
      form = row['Form']
      section = row['Section / Paragraph / Clause']
      expected_date_str = row['Days to be set to.']

      next if expected_date_str.nil? || expected_date_str.strip.empty?

      key = "#{form} - #{section}"
      # Parse the date string with the reference year
      parsed_date = parse_date(expected_date_str.strip, reference_year: reference_year || pend_date&.year || 2025)
      if parsed_date
        expected_dates[key] = parsed_date.strftime("%Y-%m-%d")
      else
        expected_dates[key] = expected_date_str.strip
      end
    end
    expected_dates
  end

  def parse_date(date_str, reference_year: nil)
    return nil if date_str.nil? || date_str.strip.empty?

    # Try MM-DD-YYYY format first
    if date_str.match?(/^\d{2}-\d{2}-\d{4}$/)
      Date.strptime(date_str, '%m-%d-%Y')
    # Try MM/DD/YYYY format
    elsif date_str.match?(/^\d{2}\/\d{2}\/\d{4}$/)
      Date.strptime(date_str, '%m/%d/%Y')
    # Try "Nov 10" or "Nov10" format (relative to reference_year or pendDate year)
    elsif (match = date_str.match(/^(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\s*(\d+)$/i))
      month_str = match[1]
      day = match[2].to_i
      month_num = Date::MONTHNAMES.index(month_str.capitalize) || Date::ABBR_MONTHNAMES.index(month_str.capitalize)
      return nil if month_num.nil?
      # Use reference_year if provided, otherwise try to infer from contract dates
      # If no reference_year, default to 2025 (the test contract year) instead of current year
      year = reference_year || 2025
      Date.new(year, month_num, day)
    else
      begin
        Date.parse(date_str)
      rescue
        nil
      end
    end
  end

  def find_date_in_analysis(analysis_result, form_name, task_name_or_section, pend_date: nil, close_date: nil)
    # Normalize search terms
    # Extract form number (e.g., "22A" from "22A Financing")
    form_number_match = form_name.match(/(\d+[A-Z]?)/i)
    form_number = form_number_match ? form_number_match[1].downcase : nil
    form_name_normalized = form_name.downcase.gsub(/[^a-z0-9]/, '')
    section_normalized = task_name_or_section.downcase.gsub(/[^a-z0-9]/, '')

    # Generate expected canonical key from CSV section
    expected_canonical = generate_expected_canonical_key(form_number, task_name_or_section)

    # Label alias mapping for fallback matching (maps extracted labels to expected section labels)
    label_aliases = {
      "Utilities Agreement" => "Term A / ¶1 agreement period",
      "Insurance Application" => "¶2 Application",
      "Insurance Contingency Waiver" => "¶2 Contingency deemed waived"
    }

    # Normalize form codes for matching (strip "Form " prefix)
    normalize_form_code = ->(form_str) {
      return nil unless form_str
      form_str.to_s.gsub(/^Form\s+/i, '').strip
    }

    # Extract section/paragraph reference from task_name_or_section (e.g., "¶1(a)", "15.", "Term A / ¶1")
    # This helps match tasks that include these references in their taskName (AI should include these)
    section_ref_match = task_name_or_section.match(/(¶\d+[a-z]?\([a-z]\)|¶\d+[a-z]?|^\d+\.|Term\s+[A-Z]\s*\/\s*¶\d+)/i)
    section_ref = section_ref_match ? section_ref_match[1].downcase.gsub(/[^a-z0-9]/, '') : nil

    # PRIORITY 1: Look for AI-extracted normalized dates first (these are what AI actually found/computed)
    # Search in dateClauses first (most specific)
    # Collect all matches and return the best one (highest match score)
    date_clauses = analysis_result['dateClauses'] || []
    section_clean = task_name_or_section.downcase.gsub(/[¶§]/i, '').gsub(/\([^)]*\)/, '')
    section_words = section_clean.split(/[^a-z0-9]+/).reject { |w| w.length < 2 }

    candidate_matches = []

    date_clauses.each do |clause|
      # PRIORITY 1: Try canonical key/relatedFieldKey first if available
      canonical_key = clause['key'] || clause['relatedFieldKey']
      if canonical_key && canonical_key == expected_canonical
        # Exact canonical match - highest priority
        if clause['normalized'].present?
          return {
            date: clause['normalized'],
            source: 'dateClause_canonical_match',
            rule_info: nil,
            ai_computed: true
          }
        elsif clause['conditional'].present?
          cond = clause['conditional']
          if cond['triggerEvent'] && pend_date
            computed_date_str = DateCalculationService.compute_date_from_rule(
              cond,
              pend_date: pend_date.strftime('%m-%d-%Y'),
              close_date: close_date&.strftime('%m-%d-%Y'),
              timezone: 'America/Los_Angeles'
            )
            if computed_date_str
              return {
                date: computed_date_str,
                source: 'dateClause_canonical_conditional_computed',
                rule_info: extract_rule_info(cond),
                ai_computed: false
              }
            end
          end
        end
      end

      # PRIORITY 2: Try label alias matching (fallback for canonical key mismatch)
      related_field_label = clause['relatedField'] || clause['relatedFieldLabel'] || ''
      if label_aliases[related_field_label] == task_name_or_section
        # Label alias match - check form code matches (use robust fallback chain)
        source_form_normalized = normalize_form_code.call(clause)
        if source_form_normalized == form_number
          if clause['normalized'].present?
            return {
              date: clause['normalized'],
              source: 'dateClause_label_alias_match',
              rule_info: nil,
              ai_computed: true
            }
          elsif clause['conditional'].present?
            cond = clause['conditional']
            if cond['triggerEvent'] && pend_date
              computed_date_str = DateCalculationService.compute_date_from_rule(
                cond,
                pend_date: pend_date.strftime('%m-%d-%Y'),
                close_date: close_date&.strftime('%m-%d-%Y'),
                timezone: 'America/Los_Angeles'
              )
              if computed_date_str
                return {
                  date: computed_date_str,
                  source: 'dateClause_label_alias_conditional_computed',
                  rule_info: extract_rule_info(cond),
                  ai_computed: false
                }
              end
            end
          end
        end
      end

      related_field = related_field_label.downcase.gsub(/[^a-z0-9]/, '')
      source_form = (clause['sourceForm'] || '').downcase.gsub(/[^a-z0-9]/, '')
      raw_text = (clause['rawText'] || '').downcase.gsub(/[^a-z0-9]/, '')

      # Match by form number - use robust fallback chain
      source_form_normalized = normalize_form_code.call(clause)

      form_matches = if form_number && source_form_normalized
        form_number == source_form_normalized
      else
        # Fallback to substring matching
        source_form_number_match = source_form.match(/(\d+[a-z]?)/)
        source_form_number = source_form_number_match ? source_form_number_match[1] : nil
        if form_number && source_form_number
          form_number == source_form_number
        else
          source_form.include?(form_name_normalized) || form_name_normalized.include?(source_form)
        end
      end

      next unless form_matches

      # Calculate match score - prioritize exact matches and matches with more keywords
      clause_text = (related_field + ' ' + raw_text).downcase
      matching_words = section_words.select { |word| clause_text.include?(word) }
      match_score = matching_words.length

      # Prioritize matches where related_field contains key section words
      field_match_score = section_words.count { |word| related_field.include?(word) }

      # Strong match criteria
      section_matches = (field_match_score >= 2) || # At least 2 keywords match in related_field
                        (match_score >= 3) || # At least 3 keywords match overall
                        (related_field.include?(section_normalized) && section_normalized.length > 10) || # Exact substring match for longer strings
                        (section_normalized.include?(related_field) && related_field.length > 10) || # Reverse exact match
                        (raw_text.include?(section_normalized) && section_normalized.length > 15) # Raw text contains section (for longer sections)

      if section_matches
        # Calculate total match score for ranking
        total_score = (field_match_score * 2) + match_score # Weight field matches higher

        # Check for AI-computed normalized date first
        if clause['normalized'].present?
          candidate_matches << {
            score: total_score,
            date: clause['normalized'],
            source: 'dateClause_normalized_ai',
            rule_info: nil,
            ai_computed: true
          }
        elsif clause['conditional'].present?
          cond = clause['conditional']
          # Always recompute from conditional logic to validate correctness
          if cond['triggerEvent'] && pend_date
            # Use DateCalculationService for consistency with production code
            computed_date_str = DateCalculationService.compute_date_from_rule(
              cond,
              pend_date: pend_date.strftime('%m-%d-%Y'),
              close_date: close_date&.strftime('%m-%d-%Y'),
              timezone: 'America/Los_Angeles'
            )
            if computed_date_str
              candidate_matches << {
                score: total_score,
                date: computed_date_str,
                source: cond['normalized'].present? ? 'dateClause_conditional_recomputed_for_validation' : 'dateClause_conditional_computed_by_test',
                rule_info: extract_rule_info(cond),
                ai_computed: cond['normalized'].present?
              }
            end
          end
          # Fallback to AI-computed if we can't recompute
          if cond['normalized'].present?
            candidate_matches << {
              score: total_score,
              date: cond['normalized'],
              source: 'dateClause_conditional_normalized_ai',
              rule_info: extract_rule_info(cond),
              ai_computed: true
            }
          end
        end
      end
    end

    # Return the best match (highest score)
    if candidate_matches.any?
      best_match = candidate_matches.max_by { |m| m[:score] }
      return best_match.except(:score)
    end

    # PRIORITY 2: Look in forms and tasks for AI-extracted dates
    forms = analysis_result['forms'] || []
    # Sort forms to prioritize those with tasks
    forms_sorted = forms.sort_by { |f| (f['tasks']&.length || 0) }.reverse
    forms_sorted.each do |form|
      form_name_match = form['name']&.downcase&.gsub(/[^a-z0-9]/, '') || ''
      # More flexible form matching - extract form number
      form_number_match = form_name_normalized.match(/(\d+)/)
      form_number_in_name = form_name_match.match(/(\d+)/)

      form_matches = if form_number && form_number_in_name
        # Match by form number (e.g., "22A" matches "Form 22A" or "Form 22A Financing")
        form_number == form_number_in_name[1].downcase
      else
        # Fallback to substring matching
        form_name_match.include?(form_name_normalized) || form_name_normalized.include?(form_name_match)
      end

      next unless form_matches

      # Check form-level dueDate (AI-extracted)
      if form['dueDate'].present?
        date_str = form['dueDate'].is_a?(Hash) ? form['dueDate']['normalized'] : form['dueDate']
        if date_str.present?
          return { date: date_str, source: 'form_dueDate_ai', rule_info: nil, ai_computed: true }
        end
      end

      # Check tasks (AI-extracted)
      tasks = form['tasks'] || []

      tasks.each do |task|
        # PRIORITY 1: Try canonical taskKey first if available
        canonical_task_key = task['taskKey']
        if canonical_task_key && canonical_task_key == expected_canonical
          # Exact canonical match - highest priority
          due_date = task['dueDate']
          if due_date.is_a?(Hash) && due_date['normalized'].present?
            return {
              date: due_date['normalized'],
              source: 'task_canonical_match',
              rule_info: extract_rule_info(due_date),
              ai_computed: true
            }
          elsif due_date.is_a?(Hash) && due_date['triggerEvent'] && pend_date
            # Compute from conditional
            computed_date_str = DateCalculationService.compute_date_from_rule(
              due_date,
              pend_date: pend_date.strftime('%m-%d-%Y'),
              close_date: close_date&.strftime('%m-%d-%Y'),
              timezone: 'America/Los_Angeles'
            )
            if computed_date_str
              return {
                date: computed_date_str,
                source: 'task_canonical_conditional_computed',
                rule_info: extract_rule_info(due_date),
                ai_computed: false
              }
            end
          end
        end

        task_name_raw = task['taskName'] || ''
        task_name = task_name_raw.downcase.gsub(/[^a-z0-9]/, '')
        task_desc = (task['taskDescription'] || '').downcase.gsub(/[^a-z0-9]/, '')

        # More flexible matching - extract key words before normalization
        # Remove paragraph markers and special chars, then extract meaningful words
        section_clean = task_name_or_section.downcase.gsub(/[¶§]/i, '').gsub(/\([^)]*\)/, '')
        section_words = section_clean.split(/[^a-z0-9]+/).reject { |w| w.length < 2 }
        task_text = (task_name + ' ' + task_desc).downcase

        # Match if key words from section appear in task
        # Also check if section contains key task words (bidirectional)
        task_words = (task_name + ' ' + task_desc).downcase.split(/[^a-z0-9]+/).reject { |w| w.length < 2 }

        # PRIORITY 1: Check if taskName includes the section/paragraph reference
        # AI should include these in taskName (e.g., "¶1(a) Loan Application", "¶8 HOA – Seller delivery")
        # This is especially important for different PSA types that may have varying structures
        section_ref_in_task = if section_ref_match && section_ref
          task_name_raw.downcase.include?(section_ref_match[1].downcase) ||
          (task_name_raw.match(/(¶\d+[a-z]?\([a-z]\)|¶\d+[a-z]?|^\d+\.|Term\s+[A-Z]\s*\/\s*¶\d+)/i) &&
           task_name_raw.downcase.gsub(/[^a-z0-9]/, '').include?(section_ref))
        else
          false
        end

        # Check for specific role matches (seller/buyer) to avoid matching wrong tasks
        section_has_seller = section_clean.include?('seller') || section_clean.include?('delivery')
        section_has_buyer = section_clean.include?('buyer') || section_clean.include?('review') || section_clean.include?('application')
        task_has_seller = task_text.include?('seller')
        task_has_buyer = task_text.include?('buyer')

        # Special handling for common patterns
        # "Term A / ¶1 agreement period" should match "utility provider information" or "agreement period"
        # "¶2 Application" should match "application for insurance" or "application"
        # "¶2 Contingency deemed waived" should match "notice of inability" or "contingency waived"
        section_has_agreement = section_clean.include?('agreement') || section_clean.include?('term')
        section_has_application = section_clean.include?('application')
        section_has_waived = section_clean.include?('waived') || section_clean.include?('contingency')
        task_has_agreement = task_text.include?('agreement') || task_text.include?('utility') || task_text.include?('provider')
        task_has_application = task_text.include?('application')
        task_has_waived = task_text.include?('waived') || task_text.include?('inability') || task_text.include?('unable')

        # If section specifies seller/buyer, task must match
        role_matches = if section_has_seller && !section_has_buyer
          task_has_seller && !task_has_buyer
        elsif section_has_buyer && !section_has_seller
          task_has_buyer && !task_has_seller
        else
          true  # No specific role requirement
        end

        # Special pattern matching for common clauses
        pattern_matches = if section_has_agreement && task_has_agreement
          true
        elsif section_has_application && task_has_application
          true
        elsif section_has_waived && task_has_waived
          true
        else
          false
        end

        # PRIORITY: If section reference is in taskName, that's a strong match
        section_matches = (section_ref_in_task && role_matches) || (
          role_matches && (
            pattern_matches ||
            section_words.any? { |word| task_text.include?(word) } ||
            task_words.any? { |word| section_clean.include?(word) } ||
            task_name.include?(section_normalized) ||
            section_normalized.include?(task_name) ||
            task_desc.include?(section_normalized) ||
            section_normalized.include?(task_desc)
          )
        )

        if section_matches
          due_date = task['dueDate']
          if due_date.is_a?(Hash)
            # Always recompute from conditional logic to validate correctness
            # This ensures we catch calculation errors even if AI computed a date
            if due_date['triggerEvent'] && pend_date
              # Use DateCalculationService for consistency with production code
              computed_date_str = DateCalculationService.compute_date_from_rule(
                due_date,
                pend_date: pend_date.strftime('%m-%d-%Y'),
                close_date: close_date&.strftime('%m-%d-%Y'),
                timezone: 'America/Los_Angeles'
              )
              if computed_date_str
                return {
                  date: computed_date_str,
                  source: due_date['normalized'].present? ? 'task_dueDate_recomputed_for_validation' : 'task_dueDate_computed_by_test',
                  rule_info: extract_rule_info(due_date),
                  ai_computed: due_date['normalized'].present?
                }
              end
            end
            # Fallback to AI-computed if we can't recompute
            if due_date['normalized'].present?
              return {
                date: due_date['normalized'],
                source: 'task_dueDate_ai',
                rule_info: extract_rule_info(due_date),
                ai_computed: true
              }
            end
          elsif due_date.is_a?(String)
            return { date: due_date, source: 'task_dueDate_string_ai', rule_info: nil, ai_computed: true } if due_date.present?
          end
        end
      end
    end

    # PRIORITY 3: If AI didn't compute a normalized date but provided conditional logic, compute it ourselves
    # This helps us validate that the rules are correct even if AI didn't compute the final date
    date_clauses.each do |clause|
      related_field = (clause['relatedField'] || '').downcase.gsub(/[^a-z0-9]/, '')
      source_form = (clause['sourceForm'] || '').downcase.gsub(/[^a-z0-9]/, '')
      raw_text = (clause['rawText'] || '').downcase.gsub(/[^a-z0-9]/, '')

      # Match by form number if available, otherwise use substring matching
      source_form_number_match = source_form.match(/(\d+[a-z]?)/)
      source_form_number = source_form_number_match ? source_form_number_match[1] : nil

      form_matches = if form_number && source_form_number
        form_number == source_form_number
      else
        source_form.include?(form_name_normalized) || form_name_normalized.include?(source_form)
      end

      # More flexible section matching - extract key words before normalization
      # Remove paragraph markers and special chars, then extract meaningful words
      section_clean = task_name_or_section.downcase.gsub(/[¶§]/i, '').gsub(/\([^)]*\)/, '')
      section_words = section_clean.split(/[^a-z0-9]+/).reject { |w| w.length < 2 }
      clause_text = (related_field + ' ' + raw_text).downcase

      # Also check if section contains key clause words (bidirectional)
      clause_words = clause_text.split(/[^a-z0-9]+/).reject { |w| w.length < 2 }
      section_matches = section_words.any? { |word| clause_text.include?(word) } ||
                        clause_words.any? { |word| section_clean.include?(word) } ||
                        related_field.include?(section_normalized) ||
                        section_normalized.include?(related_field) ||
                        raw_text.include?(section_normalized)

      if form_matches && section_matches && clause['conditional'].present?
        cond = clause['conditional']
        # AI provided conditional but didn't compute - compute it ourselves to validate the rule
        computed = compute_date_from_rule(cond, pend_date, close_date)
        if computed
          computed[:ai_computed] = false
          computed[:source] = 'dateClause_conditional_computed_by_test'
          return computed
        end
      end
    end

    # Also check tasks for conditional logic
    forms.each do |form|
      form_name_match = form['name']&.downcase&.gsub(/[^a-z0-9]/, '') || ''
      next unless form_name_match.include?(form_name_normalized) || form_name_normalized.include?(form_name_match)

      tasks = form['tasks'] || []
      tasks.each do |task|
        task_name_raw = task['taskName'] || ''
        task_name = task_name_raw.downcase.gsub(/[^a-z0-9]/, '')
        task_desc = (task['taskDescription'] || '').downcase.gsub(/[^a-z0-9]/, '')

        if task_name.include?(section_normalized) ||
           section_normalized.include?(task_name) ||
           task_desc.include?(section_normalized) ||
           section_normalized.include?(task_desc)
          due_date = task['dueDate']
          if due_date.is_a?(Hash) && !due_date['normalized'].present?
            # AI provided conditional but didn't compute - compute it ourselves
            computed = compute_date_from_rule(due_date, pend_date, close_date)
            if computed
              computed[:ai_computed] = false
              computed[:source] = 'task_dueDate_conditional_computed_by_test'
              return computed
            end
          end
        end
      end
    end

    nil
  end

  def generate_expected_canonical_key(form_number, section)
    # Generate canonical key from section string to match our generation logic
    # Example: "Term A / ¶1 agreement period" -> "FORM22K_TERM_A_P1_AGREEMENT_PERIOD"
    # This should match the normalize_section_to_key logic in EvidenceBasedProcessor
    section_key = section
      .gsub(/[¶§]/i, 'P')           # Replace paragraph symbols with P
      .gsub(/\(([^)]+)\)/) { |m| m[1].upcase.gsub(/[^A-Z]/, '') }  # Convert (a) -> A, (i) -> I
      .gsub(/[\/\s]+/, '_')          # Replace slashes and spaces with underscore
      .gsub(/[^A-Z0-9_]/i, '')       # Remove all non-alphanumeric except underscore
      .gsub(/_+/, '_')               # Collapse multiple underscores
      .gsub(/^_|_$/, '')             # Remove leading/trailing underscores
      .upcase

    "FORM#{form_number}_#{section_key}"
  end

  def build_expected_canonical_key(form_name, section)
    # Build canonical key for matching: "22a|information_verification_period"
    # Extract form number from form_name (e.g., "22A Financing" -> "22a", "22VV HO Insurance" -> "22vv")
    # Handle multi-letter form codes like 22VV, 22AA, etc.
    form_number_match = form_name.match(/(\d+[A-Z]*)/i)
    form_number = form_number_match ? form_number_match[1].downcase : nil

    # Normalize form: "22A" -> "22a", "22VV" -> "22vv"
    normalized_form = form_number || normalize_form_code(form_name)

    # Normalize field: "Information Verification Period" -> "information_verification_period"
    normalized_field = normalize_field_label(section)

    # Build key: "22a|information_verification_period"
    "#{normalized_form}|#{normalized_field}"
  end

  def normalize_field_label(field_label)
    # Normalize field label to stable key format
    # "Information Verification Period" -> "information_verification_period"
    # "Term A / ¶1 agreement period" -> "term_a_p1_agreement_period"
    # "¶1(a) Loan Application" -> "p1a_loan_application"
    # "¶2(a)(i) Seller may give Notice to Perform" -> "p2ai_seller_may_give_notice_to_perform"
    # "¶8 HOA – Seller delivery" -> "p8_hoa_seller_delivery"

    # Step 1: Replace paragraph symbols with 'p' (lowercase)
    normalized = field_label.gsub(/[¶§]/i, 'p')

    # Step 2: Handle parentheticals - convert (a) -> a, (i) -> i, etc.
    # This must happen BEFORE removing other characters
    normalized = normalized.gsub(/\(([^)]+)\)/) do |match|
      inner = match[1].downcase.gsub(/[^a-z]/, '')
      inner.empty? ? '' : inner
    end

    # Step 3: Replace slashes and spaces with underscores
    normalized = normalized.gsub(/[\/\s–-]+/, '_')  # Include en-dash and hyphen

    # Step 4: Remove all non-alphanumeric except underscore
    normalized = normalized.gsub(/[^a-z0-9_]/i, '')

    # Step 5: Collapse multiple underscores
    normalized = normalized.gsub(/_+/, '_')

    # Step 6: Remove leading/trailing underscores
    normalized = normalized.gsub(/^_|_$/, '')

    # Step 7: Convert to lowercase
    normalized.downcase
  end

  def normalize_form_code(form_str)
    # Normalize form string: "Form 22VV" -> "22vv", "22A Financing" -> "22a"
    return nil unless form_str
    form_str.to_s.gsub(/^Form\s+/i, '').strip.downcase
  end

  def build_date_clauses_map(analysis_result)
    # Build canonical key map from dateClauses (single source of truth)
    # Key format: "22a|information_verification_period"
    # Value: { date: "11-12-2025", clause: {...} }
    map = {}

    # Mapping from extracted relatedField labels to expected section formats
    # This handles the mismatch between extracted labels and CSV section strings
    field_to_section_map = {
      "Loan Application" => "¶1(a) Loan Application",
      "Seller Notice to Perform" => "¶2(a)(i) Seller may give Notice to Perform",
      "Utilities Agreement" => "Term A / ¶1 agreement period",
      "HOA Seller Delivery" => "¶8 HOA – Seller delivery",
      "Insurance Application" => "¶2 Application",
      "Insurance Contingency Waiver" => "¶2 Contingency deemed waived",
      "Earnest Money Delivery Date" => "Specific Term 7 / Earnest Money",
      "Information Verification Period" => "15. Information Verification Period",
      "Initial Inspection Period" => "¶3 Initial inspection period"
    }

    date_clauses = analysis_result['dateClauses'] || []
    date_clauses.each do |clause|
      # Only include clauses with normalized dates (resolved)
      next unless clause['normalized'].present?

      # Get form code and normalize it (must be lowercase to match expected keys)
      form_code_raw = clause['sourceFormCode'] || clause['sourceForm']
      form_code = normalize_form_code(form_code_raw)
      next unless form_code

      # Get field label
      field_label = clause['relatedField'] || clause['relatedFieldLabel'] || ''
      next if field_label.empty?

      # Try to map to expected section format, otherwise use field label as-is
      section_format = field_to_section_map[field_label] || field_label

      # Normalize field label (using section format if available)
      normalized_field = normalize_field_label(section_format)

      # Build canonical key
      canonical_key = "#{form_code}|#{normalized_field}"

      # Store with date
      map[canonical_key] = {
        date: clause['normalized'],
        clause: clause
      }

      # Also store with the raw field label normalized (for fallback matching)
      raw_normalized = normalize_field_label(field_label)
      raw_key = "#{form_code}|#{raw_normalized}"
      map[raw_key] = map[canonical_key] unless map.key?(raw_key)
    end

    map
  end

  def extract_rule_info(date_obj)
    return nil unless date_obj.is_a?(Hash)
    {
      trigger_event: date_obj['triggerEvent'],
      offset_days: date_obj['offsetDays'],
      offset_rule: date_obj['offsetRule'],
      resolution_status: date_obj['resolutionStatus']
    }
  end

  def compute_date_from_rule(date_obj, pend_date, close_date)
    return nil unless date_obj.is_a?(Hash)

    # date_obj might be the conditional itself, or it might have a 'conditional' key
    conditional = if date_obj.key?('conditional')
      date_obj['conditional']
    elsif date_obj.key?('triggerEvent') || date_obj.key?('trigger_event')
      date_obj
    else
      nil
    end

    return nil unless conditional.is_a?(Hash)

    trigger_event = conditional['triggerEvent'] || conditional['trigger_event']
    offset_days = conditional['offsetDays'] || conditional['offset_days']
    offset_rule = conditional['offsetRule'] || conditional['offset_rule']

    return nil unless trigger_event && offset_days && offset_rule

    # Determine base date from trigger event
    base_date = case trigger_event.to_s.downcase
    when 'mutual acceptance', 'mutualacceptance'
      pend_date
    when 'closing', 'closing date', 'closingdate'
      close_date
    else
      nil
    end

    return nil unless base_date

    # Compute date based on rule
    computed_date = case offset_rule.to_s.upcase
    when 'A'
      compute_rule_a_date(base_date, offset_days)
    when 'B'
      compute_rule_b_date(base_date, offset_days)
    when 'D'
      compute_rule_d_date(base_date, offset_days)
    else
      nil
    end

    return nil unless computed_date

    {
      date: computed_date.strftime('%m-%d-%Y'),
      source: 'computed_from_rule',
      rule_info: {
        trigger_event: trigger_event,
        offset_days: offset_days,
        offset_rule: offset_rule,
        base_date: base_date.strftime('%m-%d-%Y'),
        computed: true
      }
    }
  end

  def compute_rule_a_date(base_date, offset_days)
    # Rule A: Use for periods anchored to mutual acceptance (pendDate)
    # If offsetDays ≤ 5: compute using business days only
    # If offsetDays > 5: compute using calendar days; if landing on weekend/holiday, push to next business day
    # Count from the day AFTER the triggering date
    start_date = base_date + 1

    if offset_days <= 5
      add_business_days(start_date, offset_days)
    else
      result_date = start_date + offset_days
      adjust_to_business_day(result_date, forward: true)
    end
  end

  def compute_rule_b_date(base_date, offset_days)
    # Rule B: Use for periods anchored to later events
    # Calendar days; if landing on weekend/holiday, push to next business day
    # Count from the day AFTER the triggering date
    start_date = base_date + 1
    result_date = start_date + offset_days
    adjust_to_business_day(result_date, forward: true)
  end

  def compute_rule_d_date(base_date, offset_days)
    # Rule D: Use for "X days prior to Closing"
    # Count backwards using calendar days; if landing on weekend/holiday, pull to preceding business day
    # offsetDays is positive, so we subtract
    result_date = base_date - offset_days
    adjust_to_business_day(result_date, forward: false)
  end

  def add_business_days(start_date, days)
    current_date = start_date
    days_added = 0

    while days_added < days
      if business_day?(current_date)
        days_added += 1
        return current_date if days_added >= days
      end
      current_date += 1
    end

    current_date
  end

  def adjust_to_business_day(date, forward: true)
    while !business_day?(date)
      date += forward ? 1 : -1
    end
    date
  end

  def business_day?(date)
    # Not a weekend
    return false if date.saturday? || date.sunday?

    # Not a federal holiday
    !federal_holiday?(date)
  end

  def federal_holiday?(date)
    year = date.year
    holidays = [
      Date.new(year, 1, 1),   # New Year's Day
      Date.new(year, 1, third_monday(year, 1)), # MLK Day (3rd Monday of January)
      Date.new(year, 2, third_monday(year, 2)), # Presidents' Day (3rd Monday of February)
      Date.new(year, 5, last_monday(year, 5)), # Memorial Day (last Monday of May)
      Date.new(year, 7, 4),   # Independence Day
      Date.new(year, 9, first_monday(year, 9)), # Labor Day (1st Monday of September)
      Date.new(year, 10, second_monday(year, 10)), # Columbus Day (2nd Monday of October)
      Date.new(year, 11, 11), # Veterans Day
      Date.new(year, 11, fourth_thursday(year, 11)), # Thanksgiving (4th Thursday of November)
      Date.new(year, 12, 25)  # Christmas
    ]

    holidays.include?(date)
  end

  def third_monday(year, month)
    first_day = Date.new(year, month, 1)
    first_monday = first_day + (1 - first_day.wday) % 7
    (first_monday + 14).day
  end

  def last_monday(year, month)
    last_day = Date.new(year, month, -1)
    last_monday = last_day - (last_day.wday + 1) % 7
    last_monday.day
  end

  def first_monday(year, month)
    first_day = Date.new(year, month, 1)
    first_monday = first_day + (1 - first_day.wday) % 7
    first_monday.day
  end

  def second_monday(year, month)
    first_day = Date.new(year, month, 1)
    first_monday = first_day + (1 - first_day.wday) % 7
    (first_monday + 7).day
  end

  def fourth_thursday(year, month)
    first_day = Date.new(year, month, 1)
    first_thursday = first_day + (4 - first_day.wday) % 7
    (first_thursday + 21).day
  end

  def compare_dates(analysis_result, expected_dates, pend_date, close_date)
    mismatches = []
    matches = []
    missing = []

    puts "\nComparing each expected date from CSV with extracted dates..."
    puts "Using pendDate: #{pend_date&.strftime('%m-%d-%Y')}, closeDate: #{close_date&.strftime('%m-%d-%Y')}"
    puts "-" * 80

    # Build canonical key map from dateClauses (single source of truth)
    date_clauses_map = build_date_clauses_map(analysis_result)

    # Debug: Show extracted keys from dateClauses
    puts "\n=== EXTRACTED KEYS FROM DATECLAUSES ==="
    puts "Found #{date_clauses_map.length} dateClauses with normalized dates:"
    date_clauses_map.each do |canonical_key, clause_data|
      puts "  #{canonical_key} → #{clause_data[:date]}"
    end
    puts ""

    expected_dates.each do |key, expected_date_str|
      form_name, section = key.split(' - ', 2)

      # Parse expected date
      # Use pendDate year for yearless dates (e.g., "Nov26" should use pendDate.year, not current year)
      reference_year = pend_date&.year
      expected_date = parse_date(expected_date_str, reference_year: reference_year)
      if expected_date.nil?
        puts "  ⚠ SKIP: #{key} - Could not parse expected date: #{expected_date_str}"
        next
      end

      # Build expected canonical key
      expected_canonical_key = build_expected_canonical_key(form_name, section)

      # Debug: Show what we're looking for
      puts "  Looking for: #{key}"
      puts "    Expected key: #{expected_canonical_key}"

      # Try to find in dateClauses map first (primary source)
      extracted_info = if date_clauses_map[expected_canonical_key]
        puts "    ✓ Found in dateClauses map: #{date_clauses_map[expected_canonical_key][:date]}"
        {
          date: date_clauses_map[expected_canonical_key][:date],
          source: 'dateClause_canonical_key_match',
          rule_info: nil,
          ai_computed: true
        }
      else
        # Debug: Show why it didn't match
        puts "    ✗ Not found in dateClauses map"
        form_prefix = expected_canonical_key.split('|').first
        available_keys = date_clauses_map.keys.select { |k| k.start_with?("#{form_prefix}|") }
        if available_keys.any?
          puts "    Available keys for form #{form_prefix}: #{available_keys.join(', ')}"
        else
          puts "    No keys found for form #{form_prefix}"
          puts "    All available keys: #{date_clauses_map.keys.join(', ')}"
        end

        # Fallback to old find_date_in_analysis (for backward compatibility)
        find_date_in_analysis(analysis_result, form_name, section, pend_date: pend_date, close_date: close_date)
      end

      if extracted_info.nil?
        puts "  ⚠ MISSING: #{key}"
        puts "             Expected: #{expected_date_str} (#{expected_date})"
        puts "             Extracted: (not found in analysis)"
        puts "             Searching for form: '#{form_name}', section: '#{section}'"
        # Debug: show what forms/tasks exist
        forms = analysis_result['forms'] || []
        matching_forms = forms.select { |f| (f['name'] || '').downcase.include?(form_name.downcase) || form_name.downcase.include?((f['name'] || '').downcase) }
        if matching_forms.any?
          puts "             Found #{matching_forms.length} matching form(s):"
          matching_forms.each do |f|
            puts "               - #{f['name']} (#{f['tasks']&.length || 0} tasks)"
            f['tasks']&.each do |task|
              puts "                 * #{task['taskName']}"
            end
          end
        else
          puts "             No matching forms found. Available forms:"
          forms.first(5).each { |f| puts "               - #{f['name']}" }
        end
        missing << { key: key, expected: expected_date_str, expected_date: expected_date, reason: 'not found' }
        next
      end

      extracted_date_str = extracted_info[:date]
      extracted_date = parse_date(extracted_date_str)
      if extracted_date.nil?
        puts "  ⚠ PARSE ERROR: #{key}"
        puts "                 Expected: #{expected_date_str} (#{expected_date})"
        puts "                 Extracted: #{extracted_date_str} (could not parse)"
        puts "                 Source: #{extracted_info[:source]}"
        mismatches << {
          key: key,
          expected: expected_date_str,
          expected_date: expected_date,
          extracted: extracted_date_str,
          reason: 'parse error',
          source: extracted_info[:source],
          rule_info: extracted_info[:rule_info]
        }
        next
      end

      # Compare dates
      date_diff = (extracted_date - expected_date).abs
      ai_source = extracted_info[:ai_computed] ? "AI-COMPUTED" : "TEST-COMPUTED"

      if date_diff == 0
        puts "  ✓ MATCH: #{key}"
        puts "           Expected: #{expected_date_str} (#{expected_date})"
        puts "           Extracted: #{extracted_date_str} (#{extracted_date})"
        puts "           Source: #{extracted_info[:source]} (#{ai_source})"
        if extracted_info[:rule_info]
          rule = extracted_info[:rule_info]
          if rule[:computed]
            puts "           Computed from: #{rule[:trigger_event]} + #{rule[:offset_days]} days (Rule #{rule[:offset_rule]})"
            puts "           Base date: #{rule[:base_date]}"
          else
            puts "           Rule: #{rule[:trigger_event]} + #{rule[:offset_days]} days (Rule #{rule[:offset_rule]})"
          end
        end
        matches << key
      else
        direction = extracted_date > expected_date ? "LATER" : "EARLIER"
        puts "  ✗ MISMATCH: #{key}"
        puts "              Expected: #{expected_date_str} (#{expected_date})"
        puts "              Extracted: #{extracted_date_str} (#{extracted_date})"
        puts "              Difference: #{date_diff} day(s) #{direction}"
        puts "              Source: #{extracted_info[:source]} (#{ai_source})"
        if extracted_info[:rule_info]
          rule = extracted_info[:rule_info]
          if rule[:computed]
            puts "              Computed from: #{rule[:trigger_event]} + #{rule[:offset_days]} days (Rule #{rule[:offset_rule]})"
            puts "              Base date: #{rule[:base_date]}"
          else
            puts "              Rule: #{rule[:trigger_event]} + #{rule[:offset_days]} days (Rule #{rule[:offset_rule]})"
          end
        end
        mismatches << {
          key: key,
          expected: expected_date_str,
          expected_date: expected_date,
          extracted: extracted_date_str,
          extracted_date: extracted_date,
          diff_days: date_diff,
          direction: direction,
          reason: 'date mismatch',
          source: extracted_info[:source],
          ai_computed: extracted_info[:ai_computed],
          rule_info: extracted_info[:rule_info]
        }
      end
    end

    # Debug: Show key matching summary
    expected_keys = expected_dates.keys.map do |key|
      form_name, section = key.split(' - ', 2)
      build_expected_canonical_key(form_name, section)
    end

    extracted_keys_from_dateclauses = date_clauses_map.keys

    puts "\n" + "="*80
    puts "=== KEY MATCHING DEBUG ==="
    puts "="*80
    puts "Expected keys (#{expected_keys.length}):"
    expected_keys.each { |k| puts "  - #{k}" }
    puts ""
    puts "Extracted keys from dateClauses (#{extracted_keys_from_dateclauses.length}):"
    extracted_keys_from_dateclauses.each { |k| puts "  ✓ #{k}" }
    puts ""
    intersection = expected_keys & extracted_keys_from_dateclauses
    puts "Intersection (matched via dateClauses): #{intersection.length}"
    intersection.each { |k| puts "  ✓ #{k}" }
    puts ""
    missing_keys = expected_keys - extracted_keys_from_dateclauses
    if missing_keys.any?
      puts "Missing keys (expected but not found in dateClauses):"
      missing_keys.each { |k| puts "  ✗ #{k}" }
    end
    puts ""

    puts "\n" + "="*80
    puts "=== COMPARISON SUMMARY ==="
    puts "="*80
    puts "Total Expected Dates: #{expected_dates.length}"
    puts "✓ Matches: #{matches.length}"
    puts "✗ Mismatches: #{mismatches.length}"
    puts "⚠ Missing: #{missing.length}"

    if matches.any?
      puts "\n✓ MATCHED DATES (#{matches.length}):"
      matches.each { |key| puts "  - #{key}" }
    end

    if mismatches.any?
      puts "\n✗ MISMATCHED DATES (#{mismatches.length}):"
      mismatches.each do |mismatch|
        puts "  - #{mismatch[:key]}:"
        puts "    Expected: #{mismatch[:expected]} (#{mismatch[:expected_date]})"
        puts "    Extracted: #{mismatch[:extracted]} (#{mismatch[:extracted_date]})"
        puts "    Difference: #{mismatch[:diff_days]} day(s) #{mismatch[:direction]}"
      end
    end

    if missing.any?
      puts "\n⚠ MISSING DATES (#{missing.length}):"
      missing.each do |item|
        puts "  - #{item[:key]}: Expected #{item[:expected]} (#{item[:expected_date]})"
      end
    end

    # Store results for further analysis
    @mismatches = mismatches
    @matches = matches
    @missing = missing

    # Return results hash
    {
      matches: matches,
      mismatches: mismatches,
      missing: missing
    }
  end

  def check_timezone_handling(analysis_result)
    # Extract property location
    address = analysis_result['address'] || ''
    county = analysis_result['county'] || ''
    city_state = analysis_result['cityState'] || ''

    puts "Property Address: #{address}"
    puts "County: #{county}"
    puts "City/State: #{city_state}"

    # Determine timezone from location
    timezone = determine_timezone_from_location(county, city_state, address)
    puts "Determined Timezone: #{timezone}"

    # Check if AI instructions mention timezone
    # This is informational - actual timezone handling needs to be in date calculation logic
    puts "\nNote: AI service currently uses hardcoded Pacific Time (PT/PST)"
    puts "Recommendation: Use property location timezone (#{timezone}) for date calculations"
  end

  def determine_timezone_from_location(county, city_state, address)
    TimezoneService.timezone_for_location(
      county: county,
      city_state: city_state,
      address: address
    )
  end

  def inspect_forms_and_date_clauses(analysis_result)
    forms = analysis_result['forms'] || []
    date_clauses = analysis_result['dateClauses'] || []

    puts "\nForms found (#{forms.length}):"
    forms.each_with_index do |form, index|
      puts "\n  Form #{index + 1}: #{form['name']}"
      puts "    Description: #{form['description']}"
      puts "    Information: #{form['information']}"

      tasks = form['tasks'] || []
      puts "    Tasks (#{tasks.length}):"
      tasks.each do |task|
        puts "      - #{task['taskName']}"
        puts "        Description: #{task['taskDescription']}"
        if task['dueDate'].present?
          if task['dueDate'].is_a?(Hash)
            puts "        Due Date: #{task['dueDate']['normalized'] || 'unresolved'}"
            puts "          Trigger: #{task['dueDate']['triggerEvent']}"
            puts "          Offset: #{task['dueDate']['offsetDays']} days (#{task['dueDate']['offsetRule']})"
            puts "          Status: #{task['dueDate']['resolutionStatus']}"
          else
            puts "        Due Date: #{task['dueDate']}"
          end
        end
        puts "        Priority: #{task['priority']}"
        puts "        Responsible: #{task['responsible']}"
      end
    end

    puts "\nDate Clauses found (#{date_clauses.length}):"
    date_clauses.each_with_index do |clause, index|
      puts "\n  Clause #{index + 1}:"
      puts "    ID: #{clause['id']}"
      puts "    Related Field: #{clause['relatedField']}"
      puts "    Source Form: #{clause['sourceForm']}"
      puts "    Raw Text: #{clause['rawText']&.truncate(100)}"
      if clause['normalized'].present?
        puts "    Normalized: #{clause['normalized']}"
      end
      if clause['conditional'].present?
        cond = clause['conditional']
        puts "    Conditional:"
        puts "      Trigger: #{cond['triggerEvent']}"
        puts "      Offset: #{cond['offsetDays']} days (#{cond['offsetRule']})"
        puts "      Status: #{cond['resolutionStatus']}"
        puts "      Normalized: #{cond['normalized'] || 'unresolved'}"
      end
    end
  end

  def save_test_results_to_file(analysis_result, comparison_results, extraction_result)
    output_file = Rails.root.join('tmp', 'test_3_results.txt')
    FileUtils.mkdir_p(Rails.root.join('tmp'))

    puts "\n" + "="*80
    puts "=== Saving test results to file ==="
    puts "File path: #{output_file}"
    puts "="*80

    output = []
    output << "="*80
    output << "TEST RESULTS - Evidence-Based Architecture"
    output << "Generated: #{Time.now.strftime('%Y-%m-%d %H:%M:%S')}"
    output << "="*80
    output << ""

    output << "=== KEY INFORMATION ==="
    output << "pendDate: #{analysis_result['pendDate'] || 'null'}"
    output << "closeDate: #{analysis_result['closeDate'] || 'null'}"
    output << "address: #{analysis_result['address'] || 'null'}"
    output << "county: #{analysis_result['county'] || 'null'}"
    output << "cityState: #{analysis_result['cityState'] || 'null'}"
    output << "parcelNumber: #{analysis_result['parcelNumber'] || 'null'}"
    output << "amount/listingPrice: #{analysis_result['amount'] || analysis_result['listingPrice'] || 'null'}"
    output << "earnestMoney: #{analysis_result['earnestMoney'] || 'null'}"
    output << "titleCo: #{analysis_result['titleCo'] || 'null'}"
    output << "closingAgent: #{analysis_result['closingAgent'] || 'null'}"
    output << "escrowOfficer: #{analysis_result['escrowOfficer'] || 'null'}"
    output << "agentName: #{analysis_result['agentName'] || 'null'}"
    output << "fb (brokerage): #{analysis_result['fb'] || 'null'}"
    output << "brokerMintEmail: #{analysis_result['brokerMintEmail'] || 'null'}"
    output << "officeMlsNumber: #{analysis_result['officeMlsNumber'] || 'null'}"
    output << "itemsThatStay: #{analysis_result['itemsThatStay'] || 'null'}"
    output << "Forms found: #{analysis_result['forms']&.length || 0}"
    output << "Date clauses found: #{analysis_result['dateClauses']&.length || 0}"
    output << ""

      if analysis_result["metadata"] && analysis_result["metadata"]["processing_method"] == "evidence_based_two_pass"
        output << "=== NEW ARCHITECTURE DETECTED ==="
        output << "Processing method: #{analysis_result["metadata"]["processing_method"]}"
        if analysis_result["metadata"]["extracted_facts"]
          output << "Extracted facts: #{analysis_result["metadata"]["extracted_facts"].length}"
          facts_with_evidence = analysis_result["metadata"]["extracted_facts"].select { |f| f[:evidence]&.any? || f["evidence"]&.any? }
          output << "Facts with evidence anchors: #{facts_with_evidence.length}"
          output << ""
          output << "Sample facts:"
          analysis_result["metadata"]["extracted_facts"].first(10).each do |fact|
            fact_hash = fact.is_a?(Hash) ? fact : fact.to_h
            evidence_count = (fact_hash[:evidence] || fact_hash["evidence"] || []).length
            output << "  • #{fact_hash[:field_label] || fact_hash['field_label']}: #{fact_hash[:value] || fact_hash['value']} (confidence: #{fact_hash[:confidence] || fact_hash['confidence']}, source: #{fact_hash[:source] || fact_hash['source']}, evidence: #{evidence_count})"
            if evidence_count > 0
              evidence = fact_hash[:evidence] || fact_hash["evidence"]
              evidence.first(1).each do |anchor|
                anchor_hash = anchor.is_a?(Hash) ? anchor : anchor.to_h
                tier = if anchor_hash[:rects]&.any? || anchor_hash["rects"]&.any?
                  "Tier A (with bounding boxes)"
                elsif anchor_hash[:page] || anchor_hash["page"]
                  "Tier B (page + quote)"
                else
                  "Tier C (anchor_id)"
                end
                output << "    └─ Evidence: #{tier}, page: #{anchor_hash[:page] || anchor_hash['page'] || 'N/A'}, quote: #{(anchor_hash[:quote] || anchor_hash['quote'] || '')[0..50]}"
              end
            end
          end
        end
        output << ""
        output << "=== LOCATION FINDING / EVIDENCE SYSTEM ==="
        output << "The evidence system provides 3-tier location anchors for each extracted fact:"
        output << "  Tier A (best): page + bounding boxes (rects) - enables precise PDF highlighting"
        output << "  Tier B (good): page + quote + context - enables text search and highlighting"
        output << "  Tier C (fallback): anchor_id + char_range - stable reference for later resolution"
        output << ""
        output << "Each evidence anchor includes:"
        output << "  - page: 1-based page number where the fact was found"
        output << "  - quote: exact text snippet that supports the fact"
        output << "  - context_before/context_after: surrounding text for context"
        output << "  - rects: normalized bounding boxes [0-1] for PDF highlighting (Tier A only)"
        output << "  - source: extraction method (pdf_text vs ocr)"
        output << "  - extractor: which extractor produced this evidence"
        output << "  - anchor_id: stable identifier for this evidence anchor"
        output << ""
      end

    output << "=== FORMS ==="
    (analysis_result['forms'] || []).each do |form|
      output << "Form: #{form['name']}"
      output << "  Tasks: #{(form['tasks'] || []).length}"
      (form['tasks'] || []).each do |task|
        output << "    - #{task['taskName']}"
        if task['dueDate'].is_a?(Hash)
          output << "      Due Date: #{task['dueDate']['normalized'] || 'unresolved'}"
          output << "      Trigger: #{task['dueDate']['triggerEvent']}"
          output << "      Offset: #{task['dueDate']['offsetDays']} days (#{task['dueDate']['offsetRule']})"
        end
      end
      output << ""
    end

    output << "=== DATE CLAUSES ==="
    (analysis_result['dateClauses'] || []).each do |clause|
      output << "ID: #{clause['id']}"
      output << "Related Field: #{clause['relatedField']}"
      output << "Source Form: #{clause['sourceForm']}"
      output << "Normalized: #{clause['normalized'] || 'null'}"
      if clause['conditional']
        output << "  Conditional:"
        output << "    Trigger: #{clause['conditional']['triggerEvent']}"
        output << "    Offset: #{clause['conditional']['offsetDays']} days"
        output << "    Rule: #{clause['conditional']['offsetRule']}"
        output << "    Status: #{clause['conditional']['resolutionStatus']}"
      end
      output << ""
    end

    if comparison_results
      output << "=== COMPARISON RESULTS ==="
      total = (comparison_results[:matches] || []).length + (comparison_results[:mismatches] || []).length + (comparison_results[:missing] || []).length
      output << "Total Expected Dates: #{total}"
      output << "✓ Matches: #{(comparison_results[:matches] || []).length}"
      output << "✗ Mismatches: #{(comparison_results[:mismatches] || []).length}"
      output << "⚠ Missing: #{(comparison_results[:missing] || []).length}"
      output << ""

      if comparison_results[:matches] && comparison_results[:matches].any?
        output << "MATCHED DATES (#{comparison_results[:matches].length}):"
        comparison_results[:matches].each { |key| output << "  ✓ #{key}" }
        output << ""
      end

      if comparison_results[:mismatches] && comparison_results[:mismatches].any?
        output << "MISMATCHED DATES (#{comparison_results[:mismatches].length}):"
        comparison_results[:mismatches].each do |mismatch|
          output << "  ✗ #{mismatch[:key]}:"
          output << "    Expected: #{mismatch[:expected]} (#{mismatch[:expected_date]})"
          output << "    Extracted: #{mismatch[:extracted]} (#{mismatch[:extracted_date]})"
          output << "    Difference: #{mismatch[:diff_days]} day(s) #{mismatch[:direction]}"
        end
        output << ""
      end

      if comparison_results[:missing] && comparison_results[:missing].any?
        output << "MISSING DATES (#{comparison_results[:missing].length}):"
        comparison_results[:missing].each do |item|
          output << "  ⚠ #{item[:key]}: Expected #{item[:expected]} (#{item[:expected_date]})"
        end
        output << ""
      end
    end

    output << "="*80
    output << "End of test results"
    output << "="*80

    begin
      File.write(output_file, output.join("\n"))
      puts "\n" + "="*80
      puts "✓ Test results saved to: #{output_file}"
      puts "   File size: #{File.size(output_file)} bytes"
      puts "="*80
    rescue => e
      puts "\n" + "="*80
      puts "❌ ERROR: Failed to write test results file"
      puts "   Error: #{e.class}: #{e.message}"
      puts "   File path: #{output_file}"
      puts "   Backtrace:"
      e.backtrace.first(5).each { |line| puts "     #{line}" }
      puts "="*80
      raise
    end
  end
end
