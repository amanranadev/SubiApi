require 'rails_helper'
require 'json'
require 'fileutils'
require 'securerandom'

# This spec is for local debugging only and is excluded from normal test runs
# To run it explicitly: bundle exec rspec spec/services/ai/evidence_parsing_validation_spec.rb --tag debug
RSpec.describe 'Evidence-Based PSA Parsing Validation', type: :service, debug: true do
  let(:test_3_pdf_path) { Rails.root.join('ai-files', 'test_3.pdf') }
  let(:test_4_pdf_path) { Rails.root.join('ai-files', 'test_4.pdf') }
  let(:test_3_txt_path) { Rails.root.join('ai-files', 'test 3.txt') }
  let(:test_4_txt_path) { Rails.root.join('ai-files', 'test 4.txt') }
  let(:test_3_analysis_path) { Rails.root.join('tmp', 'test_3_analysis.json') }
  let(:ai_service) { Ai::AiService.new }
  let(:extraction_service) { DocumentExtractionService.new }

  before do
    # Prefer PDF files, fallback to .txt if PDFs don't exist
    pdf_files_exist = File.exist?(test_3_pdf_path) && File.exist?(test_4_pdf_path)
    txt_files_exist = File.exist?(test_3_txt_path) && File.exist?(test_4_txt_path)
    skip 'Test files not found (need either PDFs or .txt files)' unless pdf_files_exist || txt_files_exist

    api_key = Rails.application.credentials.dig(:openai, :api_key) || ENV['OPENAI_API_KEY']
    skip 'OpenAI API key not configured' unless api_key

    allow(Rails.logger).to receive(:info)
    allow(Rails.logger).to receive(:error)
    allow(Rails.logger).to receive(:warn)
    allow(Rails.logger).to receive(:debug)
  end

  describe 'Test 3 PSA Document Parsing' do
    let(:test_pdf_path) { test_3_pdf_path }
    let(:test_txt_path) { test_3_txt_path }
    let(:expected_data) do
      {
        pendDate: '11-05-2025',
        closeDate: '12-24-2025',
        address: '123 Downtown St',
        cityState: 'YourCity, WA',
        county: 'Chelan',
        parcelNumber: '0000000000111112',
        amount: 900_000.0,
        earnestMoney: 9_000.0,
        titleCo: 'Pioneer Title',
        forms: [ '21', '22A', '22D', '22J', '22K', '22T', '22VV', '35' ],
        buyers: [
          { firstName: 'Jane', lastName: 'Austin' },
          { firstName: 'Edgar', lastName: 'Allen Poe' }
        ],
        sellers: [
          { firstName: 'Mister', lastName: 'Darcy' },
          { firstName: 'Elisabeth', lastName: 'Darcy' }
        ]
      }
    end

    it 'extracts all primary data points correctly' do
      use_real_ai = ENV['USE_REAL_AI'] == 'true'

      text_content = load_text_from_pdf_or_txt(test_pdf_path, test_txt_path)
      expect(text_content).to be_present

      # Save extracted PDF text for debugging
      save_extracted_text(text_content, 'test_3_extracted_text.txt')

      metadata = {
        'transaction_category' => 'PSA',
        'use_evidence_based_processing' => true
      }

      puts "\n" + "="*80
      puts "=== Testing Test 3 PSA Document ==="
      puts "="*80

      if use_real_ai
        VCR.turned_off do
          WebMock.allow_net_connect!
          analysis_result = ai_service.analyze_text_content(text_content, metadata)
          validate_and_save(analysis_result, expected_data, 'test_3_analysis.json')
        end
      else
        VCR.use_cassette('ai/evidence_parsing_test_3', record: :new_episodes, match_requests_on: [ :method, :uri ]) do
          analysis_result = ai_service.analyze_text_content(text_content, metadata)
          validate_and_save(analysis_result, expected_data, 'test_3_analysis.json')
        end
      end
    end
  end

  describe 'Test 4 PSA Document Parsing' do
    let(:test_pdf_path) { test_4_pdf_path }
    let(:test_txt_path) { test_4_txt_path }
    let(:expected_data) do
      {
        pendDate: '12-18-2025',
        closeDate: '01-16-2026',
        address: '11397 Dodson Road NW',
        cityState: 'Ephrata, WA',
        county: 'Grant',
        parcelNumber: '131701000',
        amount: 315_000.0,
        earnestMoney: 2_000.0,
        titleCo: 'Stewart Title',
        forms: [ '21', '22A', '22D', '22K', '22R', '22S', '22T', '35', '34', '36' ],
        buyers: [
          { firstName: 'Jody', lastName: 'Marie Anderson' },
          { firstName: 'Paul', lastName: 'David Anderson' }
        ],
        sellers: [
          { firstName: 'Marion', lastName: 'Friedrich' }
        ]
      }
    end

    it 'extracts all primary data points correctly' do
      use_real_ai = ENV['USE_REAL_AI'] == 'true'

      text_content = load_text_from_pdf_or_txt(test_pdf_path, test_txt_path)
      expect(text_content).to be_present

      # Save extracted PDF text for debugging
      save_extracted_text(text_content, 'test_4_extracted_text.txt')

      metadata = {
        'transaction_category' => 'PSA',
        'use_evidence_based_processing' => true
      }

      puts "\n" + "="*80
      puts "=== Testing Test 4 PSA Document ==="
      puts "="*80

      if use_real_ai
        VCR.turned_off do
          WebMock.allow_net_connect!
          analysis_result = ai_service.analyze_text_content(text_content, metadata)
          validate_and_save(analysis_result, expected_data, 'test_4_analysis.json')
        end
      else
        VCR.use_cassette('ai/evidence_parsing_test_4', record: :new_episodes, match_requests_on: [ :method, :uri ]) do
          analysis_result = ai_service.analyze_text_content(text_content, metadata)
          validate_and_save(analysis_result, expected_data, 'test_4_analysis.json')
        end
      end
    end
  end

  def validate_and_save(analysis_result, expected_data, filename)
    # Save files FIRST (before validation that might fail) so we always have results to review
    puts "\n" + "="*80
    puts "=== SAVING ANALYSIS RESULTS ==="
    puts "="*80
    save_analysis_result(analysis_result, filename)

    puts "\n" + "="*80
    puts "=== VALIDATION RESULTS ==="
    puts "="*80

    validate_primary_facts(analysis_result, expected_data)
    validate_forms_detected(analysis_result, expected_data[:forms])
    validate_date_clauses(analysis_result)
    validate_evidence_anchors(analysis_result)
    validate_hierarchy_v2_integration(analysis_result)

    puts "\n✓ Results saved - you can review the full analysis in: tmp/#{filename}"
    puts "  Use this file to extract feedback and identify remaining issues."
  end

  private

  def save_extracted_text(text_content, filename)
    # Save to tmp (for immediate access)
    output_path = Rails.root.join('tmp', filename)
    FileUtils.mkdir_p(File.dirname(output_path))
    File.write(output_path, text_content)

    # Also save to fixtures directory (for debugging workflow)
    fixtures_path = Rails.root.join('spec', 'fixtures', 'out', filename)
    FileUtils.mkdir_p(File.dirname(fixtures_path))
    File.write(fixtures_path, text_content)

    # Also create a searchable version with key sections highlighted
    searchable_content = []
    searchable_content << "="*80
    searchable_content << "EXTRACTED PDF TEXT - #{filename}"
    searchable_content << "="*80
    searchable_content << "Total length: #{text_content.length} characters"
    searchable_content << "Total lines: #{text_content.lines.count}"
    searchable_content << ""
    searchable_content << "="*80
    searchable_content << "KEY SECTIONS"
    searchable_content << "="*80
    searchable_content << ""

    # Find and highlight key sections
    key_terms = [
      'Purchase Price',
      'Earnest Money',
      '6.',
      '7.',
      'Title Insurance',
      'Closing Agent',
      'concerning',
      'Property'
    ]

    key_terms.each do |term|
      if text_content.include?(term)
        searchable_content << "--- Found '#{term}' ---"
        # Find all occurrences
        text_content.to_enum(:scan, /#{Regexp.escape(term)}/i).each do
          match = Regexp.last_match
          start_pos = [ match.begin(0) - 200, 0 ].max
          end_pos = [ match.end(0) + 200, text_content.length ].min
          context = text_content[start_pos...end_pos]
          # Clean up context for readability
          context = context.gsub(/\n+/, "\n").strip
          searchable_content << "Context (#{match.begin(0)}):"
          searchable_content << context
          searchable_content << ""
        end
      end
    end

    searchable_content << ""
    searchable_content << "="*80
    searchable_content << "FULL TEXT"
    searchable_content << "="*80
    searchable_content << text_content

    searchable_path = Rails.root.join('tmp', filename.sub('.txt', '_searchable.txt'))
    File.write(searchable_path, searchable_content.join("\n"))

    puts "✓ Extracted text saved to: #{output_path}"
    puts "✓ Extracted text saved to fixtures: #{fixtures_path}"
    puts "✓ Searchable version saved to: #{searchable_path}"
    puts "  Text length: #{text_content.length} characters, #{text_content.lines.count} lines"
  end

  def load_text_from_pdf_or_txt(pdf_path, txt_path)
    # Prefer PDF extraction (more realistic), fallback to .txt file
    if File.exist?(pdf_path)
      extract_text_from_pdf(pdf_path)
    elsif File.exist?(txt_path)
      load_text_from_json_file(txt_path)
    else
      raise "Neither PDF nor .txt file found: #{pdf_path} or #{txt_path}"
    end
  end

  def extract_text_from_pdf(pdf_path)
    file = File.open(pdf_path, 'rb')
    result = extraction_service.extract_text(file)
    file.close

    # DocumentExtractionService returns { text: "...", ... }
    text_content = result.is_a?(Hash) ? result[:text] : result.to_s

    if text_content.nil? || text_content.strip.empty?
      raise "Failed to extract text from PDF: #{pdf_path}"
    end

    Rails.logger.info("Extracted #{text_content.length} characters from PDF: #{pdf_path}")

    # Debug: Show context around "Purchase Price" to verify extraction format
    if (i = text_content.index("Purchase Price")) || (i = text_content.index("purchase price"))
      context_start = [ i - 400, 0 ].max
      context = text_content[context_start, 900]
      puts "\n=== Purchase Price Context (from PDF extraction) ==="
      puts context
      puts "=" * 80
    end

    text_content
  rescue => e
    Rails.logger.error("Error extracting text from PDF #{pdf_path}: #{e.message}")
    raise
  end

  def load_text_from_json_file(file_path)
    content = File.read(file_path)

    # If it's a JSON wrapper, let the processor handle unwrapping (more realistic)
    # The processor's normalize_input_text will unwrap it
    if content.strip.start_with?('{') && content.include?('"content"')
      # Return the JSON string so processor can unwrap it
      return content
    end

    # If it's already plain text, return it
    content
  end

  def validate_primary_facts(analysis_result, expected_data)
    puts "\n--- Validating Primary Facts ---"

    errors = []
    warnings = []
    critical_fields = []

    if expected_data[:pendDate]
      actual_pend = analysis_result['pendDate']
      if actual_pend.nil?
        errors << "pendDate is missing (expected '#{expected_data[:pendDate]}')"
        critical_fields << 'pendDate'
      elsif actual_pend != expected_data[:pendDate]
        warnings << "pendDate mismatch: expected '#{expected_data[:pendDate]}', got '#{actual_pend}'"
      else
        puts "✓ pendDate: #{actual_pend}"
      end
    end

    if expected_data[:closeDate]
      actual_close = analysis_result['closeDate']
      if actual_close.nil?
        warnings << "closeDate is missing (expected '#{expected_data[:closeDate]}')"
      elsif actual_close.is_a?(String) && actual_close != expected_data[:closeDate]
        warnings << "closeDate mismatch: expected '#{expected_data[:closeDate]}', got '#{actual_close}'"
      elsif actual_close.is_a?(Hash)
        puts "⚠ closeDate: conditional (#{actual_close['triggerEvent']})"
      else
        puts "✓ closeDate: #{actual_close}"
      end
    end

    if expected_data[:address]
      actual_address = analysis_result['address']
      if actual_address.nil? || actual_address.strip.empty?
        errors << "address is missing (expected contains '#{expected_data[:address].split.first}')"
        critical_fields << 'address'
      elsif !actual_address.include?(expected_data[:address].split.first)
        warnings << "address may not match: expected contains '#{expected_data[:address].split.first}', got '#{actual_address}'"
      else
        puts "✓ address: #{actual_address}"
      end
    end

    if expected_data[:cityState]
      actual_city_state = analysis_result['cityState']
      if actual_city_state.nil?
        warnings << "cityState is missing (expected '#{expected_data[:cityState]}')"
      elsif actual_city_state != expected_data[:cityState]
        warnings << "cityState mismatch: expected '#{expected_data[:cityState]}', got '#{actual_city_state}'"
      else
        puts "✓ cityState: #{actual_city_state}"
      end
    end

    if expected_data[:county]
      actual_county = analysis_result['county']
      if actual_county.nil? || actual_county.to_s.strip.empty?
        warnings << "county is missing (expected '#{expected_data[:county]}')"
      elsif actual_county.to_s.downcase != expected_data[:county].downcase
        warnings << "county mismatch: expected '#{expected_data[:county]}', got '#{actual_county}'"
      else
        puts "✓ county: #{actual_county}"
      end
    end

    if expected_data[:parcelNumber]
      actual_parcel = analysis_result['parcelNumber']
      if actual_parcel.nil?
        warnings << "parcelNumber is missing (expected '#{expected_data[:parcelNumber]}')"
      elsif actual_parcel != expected_data[:parcelNumber]
        warnings << "parcelNumber mismatch: expected '#{expected_data[:parcelNumber]}', got '#{actual_parcel}'"
      else
        puts "✓ parcelNumber: #{actual_parcel}"
      end
    end

    if expected_data[:amount]
      actual_amount = analysis_result['amount']
      if actual_amount.nil?
        errors << "amount is missing (expected #{expected_data[:amount]}) - Purchase price should be extracted"
        critical_fields << 'amount'
      elsif (actual_amount - expected_data[:amount]).abs > 1.0
        errors << "amount mismatch: expected #{expected_data[:amount]}, got #{actual_amount}"
      else
        puts "✓ amount: #{actual_amount}"
      end
    end

    if expected_data[:earnestMoney]
      actual_earnest = analysis_result['earnestMoney']
      if actual_earnest.nil?
        errors << "earnestMoney is missing (expected #{expected_data[:earnestMoney]}) - Earnest money should be extracted"
        critical_fields << 'earnestMoney'
      elsif (actual_earnest - expected_data[:earnestMoney]).abs > 1.0
        errors << "earnestMoney mismatch: expected #{expected_data[:earnestMoney]}, got #{actual_earnest}"
      else
        puts "✓ earnestMoney: #{actual_earnest}"
      end
    end

    if expected_data[:titleCo]
      actual_title_co = analysis_result['titleCo']
      if actual_title_co.nil?
        warnings << "titleCo is missing (expected contains '#{expected_data[:titleCo].split.first}')"
      elsif !actual_title_co.include?(expected_data[:titleCo].split.first)
        warnings << "titleCo may not match: expected contains '#{expected_data[:titleCo].split.first}', got '#{actual_title_co}'"
      else
        puts "✓ titleCo: #{actual_title_co}"
      end
    end

    validate_parties(analysis_result, expected_data[:buyers], expected_data[:sellers], errors, warnings)

    if errors.any?
      puts "\n❌ CRITICAL ERRORS:"
      errors.each { |e| puts "  - #{e}" }
    end

    if warnings.any?
      puts "\n⚠️  WARNINGS:"
      warnings.each { |w| puts "  - #{w}" }
    end

    puts "\n📊 Summary: #{errors.length} errors, #{warnings.length} warnings"

    expect(errors).to be_empty, "Found #{errors.length} critical validation errors: #{errors.join('; ')}"
  end

  def validate_parties(analysis_result, expected_buyers, expected_sellers, errors, warnings)
    puts "\n--- Validating Parties ---"

    # Check both 'buyers'/'sellers' and 'buyersandsellers' structure
    actual_buyers = analysis_result['buyers'] || []
    actual_sellers = analysis_result['sellers'] || []

    # Also check buyersandsellers structure (camelCase, no underscore)
    # This is the primary structure used by the evidence-based processor
    buyersandsellers = analysis_result['buyersandsellers']
    if buyersandsellers
      if buyersandsellers.is_a?(Array) && buyersandsellers.any?
        # Structure: buyersandsellers: [{ buyers: [...], sellers: [...] }]
        buyersandsellers_data = buyersandsellers.first
        if buyersandsellers_data.is_a?(Hash)
          actual_buyers = buyersandsellers_data['buyers'] || [] if actual_buyers.empty?
          actual_sellers = buyersandsellers_data['sellers'] || [] if actual_sellers.empty?
        end
      elsif buyersandsellers.is_a?(Hash)
        # Structure: buyersandsellers: { buyers: [...], sellers: [...] }
        actual_buyers = buyersandsellers['buyers'] || [] if actual_buyers.empty?
        actual_sellers = buyersandsellers['sellers'] || [] if actual_sellers.empty?
      end
    end

    puts "Buyers found: #{actual_buyers.length}, expected: #{expected_buyers&.length || 0}"
    puts "Sellers found: #{actual_sellers.length}, expected: #{expected_sellers&.length || 0}"

    if expected_buyers && expected_buyers.any?
      if actual_buyers.empty?
        errors << "No buyers found (expected #{expected_buyers.length})"
      else
        expected_buyers.each_with_index do |expected_buyer, idx|
          actual_buyer = actual_buyers[idx]
          if actual_buyer
            first_match = actual_buyer['firstName']&.downcase&.include?(expected_buyer[:firstName].downcase) ||
                          expected_buyer[:firstName].downcase.include?(actual_buyer['firstName']&.downcase || '')
            last_match = actual_buyer['lastName']&.downcase&.include?(expected_buyer[:lastName].downcase) ||
                         expected_buyer[:lastName].downcase.include?(actual_buyer['lastName']&.downcase || '')

            if first_match && last_match
              puts "✓ Buyer #{idx + 1}: #{actual_buyer['firstName']} #{actual_buyer['lastName']}"
            else
              warnings << "Buyer #{idx + 1} name mismatch: expected '#{expected_buyer[:firstName]} #{expected_buyer[:lastName]}', got '#{actual_buyer['firstName']} #{actual_buyer['lastName']}'"
            end
          else
            warnings << "Missing buyer #{idx + 1}: expected '#{expected_buyer[:firstName]} #{expected_buyer[:lastName]}'"
          end
        end
      end
    end

    if expected_sellers && expected_sellers.any?
      if actual_sellers.empty?
        errors << "No sellers found (expected #{expected_sellers.length})"
      else
        expected_sellers.each_with_index do |expected_seller, idx|
          actual_seller = actual_sellers[idx]
          if actual_seller
            first_match = actual_seller['firstName']&.downcase&.include?(expected_seller[:firstName].downcase) ||
                          expected_seller[:firstName].downcase.include?(actual_seller['firstName']&.downcase || '')
            last_match = actual_seller['lastName']&.downcase&.include?(expected_seller[:lastName].downcase) ||
                         expected_seller[:lastName].downcase.include?(actual_seller['lastName']&.downcase || '')

            if first_match && last_match
              puts "✓ Seller #{idx + 1}: #{actual_seller['firstName']} #{actual_seller['lastName']}"
            else
              warnings << "Seller #{idx + 1} name mismatch: expected '#{expected_seller[:firstName]} #{expected_seller[:lastName]}', got '#{actual_seller['firstName']} #{actual_seller['lastName']}'"
            end
          else
            warnings << "Missing seller #{idx + 1}: expected '#{expected_seller[:firstName]} #{expected_seller[:lastName]}'"
          end
        end
      end
    end
  end

  def validate_forms_detected(analysis_result, expected_form_codes)
    puts "\n--- Validating Forms Detection ---"

    forms = analysis_result['forms'] || []
    detected_form_codes = forms.map { |f| f['form_code'] || f['name']&.match(/(\d+[A-Z]*)/i)&.[](1) }.compact.uniq

    missing_forms = []
    found_forms = []

    expected_form_codes.each do |expected_code|
      if detected_form_codes.include?(expected_code)
        puts "✓ Form #{expected_code} detected"
        found_forms << expected_code
      else
        puts "❌ Form #{expected_code} NOT detected"
        missing_forms << expected_code
      end
    end

    unexpected_forms = detected_form_codes - expected_form_codes
    if unexpected_forms.any?
      puts "⚠️  Unexpected forms detected: #{unexpected_forms.join(', ')}"
    end

    puts "\nTotal forms detected: #{forms.length}"
    forms.each do |form|
      tasks_count = (form['tasks'] || []).length
      form_name = form['name'] || form['form_code']
      puts "  - #{form_name}: #{tasks_count} tasks"
    end

    coverage = (found_forms.length.to_f / expected_form_codes.length * 100).round(1)
    puts "\n📊 Form Detection Coverage: #{found_forms.length}/#{expected_form_codes.length} (#{coverage}%)"

    if missing_forms.any?
      puts "⚠️  Missing forms: #{missing_forms.join(', ')}"
      if missing_forms.length > expected_form_codes.length * 0.3
        puts "❌ WARNING: More than 30% of expected forms are missing!"
      end
    end
  end

  def validate_date_clauses(analysis_result)
    puts "\n--- Validating Date Clauses ---"

    # Check both dateClauses array and forms[].tasks[].dueDate structures
    date_clauses = analysis_result['dateClauses'] || []
    forms = analysis_result['forms'] || []

    # Get top-level dates for cross-validation
    pend_date = analysis_result['pendDate']
    close_date = analysis_result['closeDate']

    # Extract all date clauses from forms
    form_date_clauses = []
    forms.each do |form|
      tasks = form['tasks'] || []
      tasks.each do |task|
        due_date = task['dueDate']
        next unless due_date

        form_date_clauses << {
          'deadline_key' => task['deadline_key'],
          'taskName' => task['taskName'],
          'form' => form['name'] || form['form_code'],
          'dueDate' => due_date,
          'task' => task
        }
      end
    end

    # Use form tasks if dateClauses is empty or has fewer items
    all_clauses = form_date_clauses.any? ? form_date_clauses : date_clauses

    puts "Total date clauses found: #{all_clauses.length}"
    puts "  - From dateClauses array: #{date_clauses.length}"
    puts "  - From forms[].tasks[].dueDate: #{form_date_clauses.length}"

    # Check for cross-field consistency
    if close_date
      closing_date_task = all_clauses.find { |c| c['deadline_key'] == 'closing_date' || (c['taskName'] || '').include?('Closing Date') }
      if closing_date_task
        task_normalized = closing_date_task.dig('dueDate', 'normalized') || closing_date_task['normalized']
        if task_normalized.nil? || task_normalized.to_s.strip.empty?
          puts "\n⚠️  WARNING: Top-level closeDate is '#{close_date}' but closing_date task is unresolved"
          puts "   The task should be populated from the top-level closeDate field"
          puts "   This indicates a post-processing issue where task dates aren't synced with top-level dates"
        elsif task_normalized != close_date
          puts "\n⚠️  WARNING: Top-level closeDate is '#{close_date}' but closing_date task has '#{task_normalized}'"
          puts "   These should match"
        end
      end
    end

    resolved_count = 0
    unresolved_count = 0
    unresolved_details = []

    all_clauses.each do |clause|
      # Handle multiple structures:
      # 1. dateClauses: { normalized: "...", conditional: {...} }
      # 2. forms[].tasks[].dueDate: { normalized: "...", triggerEvent: "...", offsetDays: ... }
      # 3. dateClauses with conditional: { conditional: { normalized: "...", triggerEvent: "..." } }

      due_date = clause['dueDate']
      if due_date.is_a?(Hash)
        # Structure from forms[].tasks[].dueDate
        normalized = due_date['normalized']
        resolution_status = due_date['resolutionStatus']
        trigger = due_date['triggerEvent']
        offset = due_date['offsetDays']
        offset_rule = due_date['offsetRule']
      elsif clause['conditional'].present?
        # Structure from dateClauses with conditional object
        conditional = clause['conditional']
        normalized = conditional['normalized'] || clause['normalized']
        resolution_status = conditional['resolutionStatus']
        trigger = conditional['triggerEvent']
        offset = conditional['offsetDays']
        offset_rule = conditional['offsetRule']
      else
        # Structure from dateClauses with direct normalized
        normalized = clause['normalized']
        resolution_status = clause['resolutionStatus'] || (clause['normalized'].present? ? 'resolved' : 'unresolved')
        trigger = nil
        offset = nil
        offset_rule = nil
      end

      task_name = clause['taskName'] || clause['deadline_key'] || clause['relatedField']
      form_name = clause['form'] ? " (#{clause['form']})" : ""

      if normalized && !normalized.to_s.strip.empty?
        resolved_count += 1
        puts "✓ #{task_name}#{form_name}: #{normalized}"
      elsif resolution_status == 'resolved' && normalized
        resolved_count += 1
        puts "✓ #{task_name}#{form_name}: #{normalized}"
      else
        unresolved_count += 1

        # Categorize unresolved dates
        is_conditional_on_event = trigger && trigger != 'mutual_acceptance' && trigger != 'closing_date'
        is_missing_data = !trigger || !offset
        is_waiting_on_closing = trigger == 'closing_date' && !analysis_result['closeDate']

        trigger_str = trigger ? trigger : 'missing'
        offset_str = offset ? "+#{offset}" : 'missing'
        rule_str = offset_rule ? " (Rule #{offset_rule})" : ''

        unresolved_details << {
          name: task_name,
          form: form_name,
          trigger: trigger_str,
          offset: offset_str,
          rule: rule_str,
          category: is_conditional_on_event ? 'conditional_event' : (is_missing_data ? 'missing_data' : 'waiting_on_trigger')
        }

        # Use different symbols for different types of unresolved
        if is_conditional_on_event
          puts "⏳ #{task_name}#{form_name}: waiting on event (#{trigger_str}, +#{offset}#{rule_str})"
        elsif is_waiting_on_closing
          puts "⏳ #{task_name}#{form_name}: waiting on closing date (#{trigger_str}, +#{offset}#{rule_str})"
        elsif is_missing_data
          puts "❌ #{task_name}#{form_name}: missing data (trigger: #{trigger_str}, offset: #{offset_str}#{rule_str})"
        else
          puts "⚠️  #{task_name}#{form_name}: unresolved (trigger: #{trigger_str}, offset: #{offset_str}#{rule_str})"
        end
      end
    end

    puts "\n📊 Date Resolution Summary:"
    puts "  Resolved: #{resolved_count}"
    puts "  Unresolved: #{unresolved_count}"

    if unresolved_count > 0
      resolution_rate = (resolved_count.to_f / all_clauses.length * 100).round(1)
      puts "  Resolution Rate: #{resolution_rate}%"

      # Check for explicit dates in rawText that weren't extracted
      explicit_dates_missed = []
      all_clauses.each do |clause|
        raw_text = clause['rawText'] || clause['rawText'] || ''
        # Look for date patterns in rawText
        date_patterns = [
          /\b(\d{1,2}[\/\-]\d{1,2}[\/\-]\d{2,4})\b/,
          /\b(January|February|March|April|May|June|July|August|September|October|November|December)\s+\d{1,2},?\s+\d{4}\b/i
        ]

        date_patterns.each do |pattern|
          matches = raw_text.scan(pattern)
          matches.each do |match|
            date_str = match.is_a?(Array) ? match.first : match
            next unless date_str

            # Check if this date wasn't extracted
            normalized = clause['normalized'] || clause.dig('dueDate', 'normalized') || clause.dig('conditional', 'normalized')
            if normalized.nil? || normalized.to_s.strip.empty?
              task_name = clause['taskName'] || clause['deadline_key'] || clause['relatedField']
              form_name = clause['form'] || clause['sourceForm']
              explicit_dates_missed << {
                task: task_name,
                form: form_name,
                date_in_text: date_str,
                raw_text_snippet: raw_text[0..100]
              }
              break # Only report once per clause
            end
          end
        end
      end

      # Categorize unresolved dates
      conditional_events = unresolved_details.count { |d| d[:category] == 'conditional_event' }
      missing_data = unresolved_details.count { |d| d[:category] == 'missing_data' }
      waiting_on_closing = unresolved_details.count { |d| d[:category] == 'waiting_on_trigger' }

      # Calculate "actionable" resolution rate (excluding conditional events)
      actionable_total = all_clauses.length - conditional_events
      actionable_resolved = resolved_count
      actionable_rate = actionable_total > 0 ? (actionable_resolved.to_f / actionable_total * 100).round(1) : 100

      puts "\n  Unresolved Breakdown:"
      puts "    - Conditional on other events: #{conditional_events} (expected to be unresolved)"
      puts "    - Missing trigger/offset data: #{missing_data} (needs investigation)"
      puts "    - Waiting on closing date: #{waiting_on_closing} (will resolve when closing date is set)"

      puts "\n  Actionable Resolution Rate: #{actionable_resolved}/#{actionable_total} (#{actionable_rate}%)"
      puts "    (Excludes #{conditional_events} dates that are conditional on other events)"

      if actionable_rate < 70
        puts "\n❌ WARNING: Less than 70% of actionable dates are resolved!"
        puts "   This indicates a problem with date extraction or post-processing."
        if missing_data > 0
          puts "   #{missing_data} date(s) are missing trigger events or offset days - these need investigation."
        end
      elsif actionable_rate < 90
        puts "\n⚠️  WARNING: Less than 90% of actionable dates are resolved."
        puts "   Some dates may need manual review or improved extraction logic."
      else
        puts "\n✓ Good actionable date resolution rate"
      end

      # Show specific missing data issues
      if missing_data > 0
        puts "\n  Dates with Missing Data:"
        unresolved_details.select { |d| d[:category] == 'missing_data' }.each do |detail|
          puts "    - #{detail[:name]}#{detail[:form]}: trigger=#{detail[:trigger]}, offset=#{detail[:offset]}"
        end
      end

      # Show explicit dates that were missed
      if explicit_dates_missed.any?
        puts "\n  ⚠️  Explicit Dates Found in Text But Not Extracted:"
        explicit_dates_missed.uniq { |d| [ d[:task], d[:date_in_text] ] }.each do |missed|
          puts "    - #{missed[:task]} (#{missed[:form]}): Found '#{missed[:date_in_text]}' in text"
          puts "      Text snippet: #{missed[:raw_text_snippet]}..."
        end
        puts "  This indicates the date extraction logic needs improvement."
      end
    end
  end

  def validate_evidence_anchors(analysis_result)
    puts "\n--- Validating Evidence Anchors ---"

    metadata = analysis_result['metadata'] || {}
    extracted_facts = metadata['extracted_facts'] || []

    facts_with_evidence = extracted_facts.select do |fact|
      evidence = fact[:evidence] || fact['evidence']
      evidence && evidence.any?
    end

    puts "Total facts: #{extracted_facts.length}"
    puts "Facts with evidence: #{facts_with_evidence.length}"

    facts_coverage = extracted_facts.length > 0 ? (facts_with_evidence.length.to_f / extracted_facts.length * 100).round(1) : 0
    puts "Facts evidence coverage: #{facts_coverage}%"

    if facts_coverage < 50
      puts "⚠️  WARNING: Less than 50% of facts have evidence anchors"
    elsif facts_coverage < 70
      puts "⚠️  WARNING: Less than 70% of facts have evidence anchors"
    else
      puts "✓ Good facts evidence coverage"
    end

    # Check dateClauses for evidence
    date_clauses = analysis_result['dateClauses'] || []
    clauses_with_evidence = date_clauses.select do |clause|
      # Evidence might be in the clause itself or in related tasks
      clause['evidence'] && clause['evidence'].any?
    end

    puts "\nDate clauses: #{date_clauses.length}"
    puts "Date clauses with evidence: #{clauses_with_evidence.length}"

    clauses_coverage = date_clauses.length > 0 ? (clauses_with_evidence.length.to_f / date_clauses.length * 100).round(1) : 0
    puts "Date clauses evidence coverage: #{clauses_coverage}%"

    if clauses_coverage < 30
      puts "⚠️  WARNING: Less than 30% of date clauses have evidence anchors"
      puts "   Evidence anchors help trace where dates came from in the document"
    elsif clauses_coverage < 50
      puts "⚠️  WARNING: Less than 50% of date clauses have evidence anchors"
    else
      puts "✓ Good date clauses evidence coverage"
    end

    # Check forms/tasks (they may not have evidence directly, but check anyway)
    forms = analysis_result['forms'] || []
    forms_with_task_evidence = forms.select do |form|
      tasks = form['tasks'] || []
      tasks.any? { |task| task['evidence'] && task['evidence'].any? }
    end

    puts "\nForms with task evidence: #{forms_with_task_evidence.length} / #{forms.length}"
    puts "  (Note: Evidence is typically in dateClauses or extracted_facts, not directly on tasks)"
  end

  def validate_hierarchy_v2_integration(analysis_result)
    puts "\n--- Validating Hierarchy V2 Integration ---"

    forms = analysis_result['forms'] || []
    tasks_with_hierarchy = 0
    tasks_with_wbs = 0
    tasks_with_waiting = 0
    hierarchy_issues = []

    forms.each do |form|
      form_name = form['name'] || form['form_code']
      tasks = form['tasks'] || []

      tasks.each do |task|
        has_hierarchy = task['wbs'] || task['hierarchy_level'] || task['ui_level'] || task['rule_id']
        has_wbs = task['wbs'].present?
        is_waiting = task['waiting_for_trigger'] == true

        if has_hierarchy
          tasks_with_hierarchy += 1
          tasks_with_wbs += 1 if has_wbs
          tasks_with_waiting += 1 if is_waiting

          # Validate hierarchy v2 task structure
          if has_wbs
            wbs = task['wbs']
            rule_id = task['rule_id']
            hierarchy_level = task['hierarchy_level']
            ui_level = task['ui_level']

            # Check for expected hierarchy fields
            missing_fields = []
            missing_fields << 'rule_id' unless rule_id
            missing_fields << 'hierarchy_level' unless hierarchy_level
            missing_fields << 'ui_level' unless ui_level

            if missing_fields.any?
              hierarchy_issues << "#{form_name} - #{task['taskName']} (WBS #{wbs}): missing #{missing_fields.join(', ')}"
            end

            # Validate FIRPTA task specifically (WBS '2')
            if task['deadline_key'] == 'firpta_certification' && wbs == '2'
              due_date = task['dueDate'] || {}
              trigger = due_date['triggerEvent']
              offset_days = due_date['offsetDays']
              offset_rule = due_date['offsetRule']
              normalized = due_date['normalized']

              if trigger != 'mutual_acceptance'
                hierarchy_issues << "FIRPTA (WBS 2): wrong trigger '#{trigger}' (expected 'mutual_acceptance')"
              end
              if offset_days != 10
                hierarchy_issues << "FIRPTA (WBS 2): wrong offsetDays #{offset_days} (expected 10)"
              end
              if offset_rule != 'A'
                hierarchy_issues << "FIRPTA (WBS 2): wrong offsetRule '#{offset_rule}' (expected 'A')"
              end
              unless normalized
                hierarchy_issues << "FIRPTA (WBS 2): missing normalized date (should be 10 days after mutual acceptance)"
              end
            end
          end
        end
      end
    end

    total_tasks = forms.sum { |f| (f['tasks'] || []).length }
    hierarchy_coverage = total_tasks > 0 ? (tasks_with_hierarchy.to_f / total_tasks * 100).round(1) : 0

    puts "Total tasks: #{total_tasks}"
    puts "Tasks with hierarchy v2 fields: #{tasks_with_hierarchy} (#{hierarchy_coverage}%)"
    puts "Tasks with WBS: #{tasks_with_wbs}"
    puts "Tasks waiting for trigger: #{tasks_with_waiting}"

    if hierarchy_coverage < 30
      puts "⚠️  WARNING: Less than 30% of tasks have hierarchy v2 fields"
      puts "   Hierarchy v2 integration may not be working correctly"
    elsif hierarchy_coverage < 70
      puts "⚠️  WARNING: Less than 70% of tasks have hierarchy v2 fields"
      puts "   Some tasks may not be using hierarchy v2 engine"
    else
      puts "✓ Good hierarchy v2 coverage"
    end

    if hierarchy_issues.any?
      puts "\n⚠️  Hierarchy V2 Issues Found:"
      hierarchy_issues.each { |issue| puts "  - #{issue}" }
    else
      puts "✓ No hierarchy v2 validation issues found"
    end

    # Check for parent-child relationships
    parent_child_pairs = []
    forms.each do |form|
      tasks = form['tasks'] || []
      tasks.each do |task|
        wbs = task['wbs']
        next unless wbs

        if wbs.include?('.')
          parent_wbs = wbs.split('.').first
          parent_task = tasks.find { |t| t['wbs'] == parent_wbs }
          if parent_task
            parent_child_pairs << {
              parent: "#{parent_task['taskName']} (WBS #{parent_wbs})",
              child: "#{task['taskName']} (WBS #{wbs})"
            }
          end
        end
      end
    end

    if parent_child_pairs.any?
      puts "\n✓ Found #{parent_child_pairs.length} parent-child relationships:"
      parent_child_pairs.first(5).each do |pair|
        puts "  - #{pair[:parent]} → #{pair[:child]}"
      end
      puts "  ... (#{parent_child_pairs.length - 5} more)" if parent_child_pairs.length > 5
    end
  end

  def save_analysis_result(analysis_result, filename)
    output_path = Rails.root.join('tmp', filename)
    FileUtils.mkdir_p(File.dirname(output_path))

    # Save with pretty formatting for readability
    json_output = JSON.pretty_generate(analysis_result)
    File.write(output_path, json_output)

    # Also save a summary file for quick review
    summary_path = Rails.root.join('tmp', filename.sub('.json', '_summary.txt'))
    summary = generate_summary(analysis_result)
    File.write(summary_path, summary)

    puts "\n✓ Full analysis result saved to: #{output_path}"
    puts "✓ Summary saved to: #{summary_path}"
    puts "  File sizes: #{File.size(output_path)} bytes (full), #{File.size(summary_path)} bytes (summary)"

    # Print summary to stdout for immediate feedback
    puts "\n" + "="*80
    puts "=== ANALYSIS SUMMARY (for quick review) ==="
    puts "="*80
    puts summary
    puts "="*80
  end

  def generate_summary(analysis_result)
    summary = []
    summary << "="*80
    summary << "ANALYSIS SUMMARY"
    summary << "="*80
    summary << ""

    # Primary facts
    summary << "PRIMARY FACTS:"
    summary << "  pendDate: #{analysis_result['pendDate'] || 'MISSING'}"
    summary << "  closeDate: #{analysis_result['closeDate'] || 'MISSING'}"
    summary << "  address: #{analysis_result['address'] || 'MISSING'}"
    summary << "  cityState: #{analysis_result['cityState'] || 'MISSING'}"
    summary << "  county: #{analysis_result['county'] || 'MISSING'}"
    summary << "  parcelNumber: #{analysis_result['parcelNumber'] || 'MISSING'}"
    summary << "  amount: #{analysis_result['amount'] || 'MISSING'}"
    summary << "  earnestMoney: #{analysis_result['earnestMoney'] || 'MISSING'}"
    summary << "  titleCo: #{analysis_result['titleCo'] || 'MISSING'}"
    summary << "  closingAgent: #{analysis_result['closingAgent'] || 'MISSING'}"
    summary << ""

    # Parties
    buyers = analysis_result['buyers'] || []
    sellers = analysis_result['sellers'] || []
    summary << "PARTIES:"
    summary << "  Buyers: #{buyers.length}"
    buyers.each_with_index do |buyer, i|
      name = buyer.is_a?(Hash) ? "#{buyer['firstName']} #{buyer['lastName']}" : buyer.to_s
      summary << "    #{i+1}. #{name}"
    end
    summary << "  Sellers: #{sellers.length}"
    sellers.each_with_index do |seller, i|
      name = seller.is_a?(Hash) ? "#{seller['firstName']} #{seller['lastName']}" : seller.to_s
      summary << "    #{i+1}. #{name}"
    end
    summary << ""

    # Forms
    forms = analysis_result['forms'] || []
    summary << "FORMS DETECTED: #{forms.length}"
    forms.each do |f|
      form_name = f.is_a?(Hash) ? (f['formNumber'] || f['form_code'] || f['formNumber']) : f.to_s
      summary << "  - #{form_name}"
    end
    summary << ""

    # Date clauses
    date_clauses = analysis_result['dateClauses'] || []
    summary << "DATE CLAUSES: #{date_clauses.length} total"
    resolved = date_clauses.count { |c| c['normalized'] && !c['normalized'].empty? }
    summary << "  Resolved: #{resolved}"
    summary << "  Unresolved: #{date_clauses.length - resolved}"
    summary << ""

    # Hierarchy V2 Integration
    forms = analysis_result['forms'] || []
    total_tasks = forms.sum { |f| (f['tasks'] || []).length }
    tasks_with_hierarchy = forms.sum do |f|
      (f['tasks'] || []).count { |t| t['wbs'] || t['hierarchy_level'] || t['ui_level'] || t['rule_id'] }
    end
    tasks_with_wbs = forms.sum { |f| (f['tasks'] || []).count { |t| t['wbs'].present? } }
    tasks_waiting = forms.sum { |f| (f['tasks'] || []).count { |t| t['waiting_for_trigger'] == true } }

    summary << "HIERARCHY V2 INTEGRATION:"
    summary << "  Total tasks: #{total_tasks}"
    summary << "  Tasks with hierarchy fields: #{tasks_with_hierarchy} (#{total_tasks > 0 ? (tasks_with_hierarchy.to_f / total_tasks * 100).round(1) : 0}%)"
    summary << "  Tasks with WBS: #{tasks_with_wbs}"
    summary << "  Tasks waiting for trigger: #{tasks_waiting}"
    summary << ""

    # Check FIRPTA specifically
    firpta_task = forms.flat_map { |f| f['tasks'] || [] }.find { |t| t['deadline_key'] == 'firpta_certification' && t['wbs'] == '2' }
    if firpta_task
      due_date = firpta_task['dueDate'] || {}
      summary << "FIRPTA (WBS 2) Validation:"
      summary << "  Trigger: #{due_date['triggerEvent'] || 'MISSING'} (expected: mutual_acceptance)"
      summary << "  Offset: #{due_date['offsetDays'] || 'MISSING'} days (expected: 10)"
      summary << "  Rule: #{due_date['offsetRule'] || 'MISSING'} (expected: A)"
      summary << "  Date: #{due_date['normalized'] || 'UNRESOLVED'}"
      if due_date['triggerEvent'] == 'mutual_acceptance' && due_date['offsetDays'] == 10 && due_date['offsetRule'] == 'A' && due_date['normalized']
        summary << "  ✓ FIRPTA task correctly configured"
      else
        summary << "  ❌ FIRPTA task has issues"
      end
      summary << ""
    end

    # Key issues
    issues = []
    issues << "amount is missing" if analysis_result['amount'].nil?
    issues << "earnestMoney is missing" if analysis_result['earnestMoney'].nil?
    issues << "pendDate is missing" if analysis_result['pendDate'].nil?
    issues << "closeDate is missing" if analysis_result['closeDate'].nil?
    issues << "county is missing" if analysis_result['county'].nil?

    if issues.any?
      summary << "KEY ISSUES:"
      issues.each { |issue| summary << "  ❌ #{issue}" }
    else
      summary << "✓ All primary facts extracted successfully"
    end

    summary << ""
    summary << "="*80
    summary << "Generated: #{Time.current}"
    summary << "="*80

    summary.join("\n")
  end

  describe 'JSON unwrapping regression test' do
    let(:processor) { Ai::EvidenceBasedProcessor.new }

    it 'unwraps JSON wrapper with Hash content correctly' do
      # Simulate test fixture format: { "rawFile": "...", "content": { "<uuid>": "actual text" } }
      uuid = SecureRandom.uuid
      actual_text = "This is the actual contract text with Purchase Price: $ 315,000.00 and other content." + " " * 500  # Ensure > 500 chars
      json_wrapper = {
        "rawFile" => "test.pdf",
        "content" => {
          uuid => actual_text
        }
      }.to_json

      metadata = {}
      # normalize_input_text is private, use send to test it
      result = processor.send(:normalize_input_text, json_wrapper, metadata)

      expect(result).to eq(actual_text)
      expect(result).not_to start_with('{')
      expect(result).not_to include('"content"')
      expect(result).to include('Purchase Price')
      expect(metadata["rawFile"]).to eq("test.pdf")
    end

    it 'unwraps JSON wrapper with String content correctly' do
      # Simulate format: { "rawFile": "...", "content": "actual text" }
      actual_text = "This is the actual contract text with Earnest Money: $ 2,000.00" + " " * 500  # Ensure > 500 chars
      json_wrapper = {
        "rawFile" => "test.pdf",
        "content" => actual_text
      }.to_json

      metadata = {}
      # normalize_input_text is private, use send to test it
      result = processor.send(:normalize_input_text, json_wrapper, metadata)

      expect(result).to eq(actual_text)
      expect(result).not_to start_with('{')
      expect(result).to include('Earnest Money')
      expect(metadata["rawFile"]).to eq("test.pdf")
    end

    it 'handles plain text without unwrapping' do
      plain_text = "This is plain contract text without JSON wrapper."
      metadata = {}
      # normalize_input_text is private, use send to test it
      result = processor.send(:normalize_input_text, plain_text, metadata)

      expect(result).to eq(plain_text)
    end
  end
end
