require 'rails_helper'
require 'json'
require 'date'
require 'fileutils'

# VALIDATION TEST HARNESS - For validating extracted data from analysis JSON files
# This test validates that data extracted in analysis files (like tmp/test_3_analysis.json)
# is correct and can help debug extraction errors.
#
# Usage:
#   # Generate analysis from a PDF file:
#   PDF_FILE=ai-files/test_3.pdf rspec spec/services/ai/analysis_validation_spec.rb --tag generate
#
#   # Generate with custom output file:
#   PDF_FILE=ai-files/test_3.pdf OUTPUT_FILE=tmp/my_analysis.json rspec spec/services/ai/analysis_validation_spec.rb --tag generate
#
#   # Generate with custom transaction category:
#   PDF_FILE=ai-files/test_3.pdf TRANSACTION_CATEGORY=LISTING rspec spec/services/ai/analysis_validation_spec.rb --tag generate
#
#   # Validate a specific analysis file:
#   ANALYSIS_FILE=tmp/test_3_analysis.json rspec spec/services/ai/analysis_validation_spec.rb --tag validation
#
#   # Validate all analysis files in tmp/:
#   rspec spec/services/ai/analysis_validation_spec.rb --tag validation
#
#   # Or with a pattern:
#   ANALYSIS_PATTERN=tmp/test_*_analysis.json rspec spec/services/ai/analysis_validation_spec.rb --tag validation
# NOTE: This test is excluded from normal test runs. To run it explicitly:
#   rspec spec/services/ai/analysis_validation_spec.rb --tag validation
#   rspec spec/services/ai/analysis_validation_spec.rb --tag generate
RSpec.describe 'Analysis Validation Test Harness', type: :service do
  let(:analysis_file) { ENV['ANALYSIS_FILE'] || Rails.root.join('tmp', 'test_3_analysis.json') }
  let(:analysis_pattern) { ENV['ANALYSIS_PATTERN'] || nil }
  let(:output_file) { Rails.root.join('tmp', 'validation_results.txt') }
  let(:pdf_file_path) { ENV['PDF_FILE'] }
  let(:generated_output_file) { ENV['OUTPUT_FILE'] || nil }
  let(:transaction_category) { ENV['TRANSACTION_CATEGORY'] || 'PSA' }

  before do
    FileUtils.mkdir_p(Rails.root.join('tmp'))
    allow(Rails.logger).to receive(:info)
    allow(Rails.logger).to receive(:error)
    allow(Rails.logger).to receive(:warn)
    allow(Rails.logger).to receive(:debug)
  end

  describe 'generating analysis from PDF files', generate: true do
    let(:extraction_service) { DocumentExtractionService.new }
    let(:ai_service) { Ai::AiService.new }

    it 'extracts and analyzes PDF file, saving analysis JSON', generate: true do
      unless pdf_file_path
        skip "No PDF file specified. Set PDF_FILE environment variable (e.g., PDF_FILE=ai-files/test_3.pdf)"
      end

      pdf_path = if pdf_file_path.start_with?('/')
        pdf_file_path
      else
        Rails.root.join(pdf_file_path).to_s
      end

      unless File.exist?(pdf_path)
        skip "PDF file not found: #{pdf_path}"
      end

      api_key = Rails.application.credentials.dig(:openai, :api_key) || ENV['OPENAI_API_KEY']
      unless api_key
        skip "OpenAI API key not configured. Set OPENAI_API_KEY environment variable or configure in Rails credentials."
      end

      use_real_ai = ENV['USE_REAL_AI'] != 'false'
      use_vcr = !use_real_ai && ENV['USE_VCR'] == 'true'

      if use_vcr
        cassette_name = "ai/analysis_generation_#{File.basename(pdf_path, '.*').gsub(/[^a-z0-9]/i, '_')}"
        VCR.use_cassette(cassette_name, record: :new_episodes, match_requests_on: [ :method, :uri ]) do
          generate_analysis_from_pdf(pdf_path, extraction_service, ai_service)
        end
      else
        if use_real_ai
          puts "\n⚠️  Making REAL API calls to OpenAI - this will incur API costs"
          puts "   Set USE_REAL_AI=false to use VCR cassettes instead"
          puts "   Starting in 3 seconds..."
          sleep(3)
        end

        VCR.turned_off do
          WebMock.allow_net_connect! if use_real_ai
          generate_analysis_from_pdf(pdf_path, extraction_service, ai_service)
        end
      end
    end
  end

  describe 'validating analysis JSON files', validation: true do
    it 'validates extracted data structure and correctness', validation: true do
      files_to_validate = if analysis_pattern
        pattern_path = if analysis_pattern.start_with?('/')
          analysis_pattern
        else
          Rails.root.join(analysis_pattern).to_s
        end
        Dir.glob(pattern_path)
      elsif File.exist?(analysis_file)
        [ analysis_file ]
      else
        []
      end

      if files_to_validate.empty?
        skip "No analysis files found. Set ANALYSIS_FILE or ANALYSIS_PATTERN environment variable."
      end

      all_results = {}

      files_to_validate.each do |file_path|
        puts "\n" + "="*80
        puts "=== Validating: #{File.basename(file_path)} ==="
        puts "="*80

        unless File.exist?(file_path)
          puts "⚠️  File not found: #{file_path}"
          next
        end

        begin
          analysis_data = JSON.parse(File.read(file_path))
        rescue JSON::ParserError => e
          puts "❌ Invalid JSON: #{e.message}"
          all_results[file_path] = { valid: false, errors: [ "Invalid JSON: #{e.message}" ] }
          next
        end

        validation_result = validate_analysis(analysis_data, file_path)
        all_results[file_path] = validation_result

        print_validation_summary(validation_result, file_path)
      end

      save_validation_results(all_results)

      # Fail if any file had critical errors
      critical_failures = all_results.values.select { |r| r[:critical_errors]&.any? }
      if critical_failures.any?
        failure_msg = "Found #{critical_failures.length} file(s) with critical validation errors"
        expect(critical_failures).to be_empty, failure_msg
      end
    end
  end

  private

  def generate_analysis_from_pdf(pdf_path, extraction_service, ai_service)
    puts "\n" + "="*80
    puts "=== Generating Analysis from PDF ==="
    puts "="*80
    puts "PDF File: #{pdf_path}"
    puts "Transaction Category: #{transaction_category}"
    puts "="*80

    # Step 1: Extract text from PDF
    puts "\n=== Step 1: Extracting text from PDF ==="
    pdf_file = File.open(pdf_path, 'rb')
    extraction_result = extraction_service.extract_text(pdf_file)
    pdf_file.close

    unless extraction_result[:text].present?
      raise "Failed to extract text from PDF"
    end

    puts "✓ Extracted #{extraction_result[:text].length} characters from PDF"
    puts "  Method: #{extraction_result[:method] || 'unknown'}"
    puts "  Scanned: #{extraction_result[:scanned] || false}"
    puts "  First 200 chars: #{extraction_result[:text][0..200]}..."

    # Step 2: Analyze text with AI service
    puts "\n=== Step 2: Analyzing text with AI service ==="
    puts "=== Using NEW EVIDENCE-BASED ARCHITECTURE ==="
    puts "="*80

    metadata = {
      'transaction_category' => transaction_category,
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

    # Step 3: Determine output file path
    output_path = if generated_output_file
      if generated_output_file.start_with?('/')
        generated_output_file
      else
        Rails.root.join(generated_output_file).to_s
      end
    else
      base_name = File.basename(pdf_path, '.*')
      Rails.root.join('tmp', "#{base_name}_analysis.json").to_s
    end

    # Step 4: Save analysis result
    puts "\n=== Step 3: Saving analysis result ==="
    FileUtils.mkdir_p(File.dirname(output_path))
    File.write(output_path, JSON.pretty_generate(analysis_result))
    puts "✓ Analysis saved to: #{output_path}"
    puts "   File size: #{File.size(output_path)} bytes"

    # Step 5: Show summary
    puts "\n=== Analysis Summary ==="
    puts "pendDate: #{analysis_result['pendDate'] || 'null'}"
    puts "closeDate: #{analysis_result['closeDate'] || 'null'}"
    puts "address: #{analysis_result['address'] || 'null'}"
    puts "Forms found: #{analysis_result['forms']&.length || 0}"
    puts "Date clauses found: #{analysis_result['dateClauses']&.length || 0}"
    if analysis_result["metadata"] && analysis_result["metadata"]["extracted_facts"]
      puts "Extracted facts: #{analysis_result["metadata"]["extracted_facts"].length}"
    end

    # Step 6: Optionally validate the generated analysis
    if ENV['VALIDATE_AFTER_GENERATE'] == 'true'
      puts "\n=== Step 4: Validating generated analysis ==="
      validation_result = validate_analysis(analysis_result, output_path)
      print_validation_summary(validation_result, output_path)

      if validation_result[:critical_errors]&.any?
        puts "\n⚠️  WARNING: Generated analysis has critical errors"
      end
    else
      puts "\n💡 Tip: Set VALIDATE_AFTER_GENERATE=true to validate the generated analysis"
    end

    puts "\n" + "="*80
    puts "✅ Analysis generation complete!"
    puts "="*80
    puts "\nTo validate this analysis file, run:"
    puts "  ANALYSIS_FILE=#{output_path} rspec spec/services/ai/analysis_validation_spec.rb --tag validation"
    puts "="*80
  end

  def validate_analysis(analysis_data, file_path)
    errors = []
    warnings = []
    critical_errors = []
    info = {}

    puts "\n=== VALIDATION CHECKS ==="

    # 1. Validate top-level required fields
    validate_top_level_fields(analysis_data, errors, warnings, critical_errors, info)

    # 2. Validate date formats and consistency
    validate_dates(analysis_data, errors, warnings, critical_errors, info)

    # 3. Validate forms structure
    validate_forms(analysis_data, errors, warnings, critical_errors, info)

    # 4. Validate date clauses
    validate_date_clauses(analysis_data, errors, warnings, critical_errors, info)

    # 5. Validate metadata and extracted facts
    validate_metadata(analysis_data, errors, warnings, critical_errors, info)

    # 6. Validate evidence anchors
    validate_evidence_anchors(analysis_data, errors, warnings, critical_errors, info)

    # 7. Cross-field validation
    validate_cross_field_consistency(analysis_data, errors, warnings, critical_errors, info)

    {
      valid: errors.empty? && critical_errors.empty?,
      errors: errors,
      warnings: warnings,
      critical_errors: critical_errors,
      info: info,
      file_path: file_path
    }
  end

  def validate_top_level_fields(analysis_data, errors, warnings, critical_errors, info)
    puts "\n1. Validating top-level fields..."

    required_fields = [ 'pendDate', 'closeDate', 'address' ]
    required_fields.each do |field|
      if analysis_data[field].nil? || analysis_data[field].to_s.strip.empty?
        critical_errors << "Missing required field: #{field}"
        puts "  ❌ Missing: #{field}"
      else
        puts "  ✓ Found: #{field} = #{analysis_data[field]}"
      end
    end

    optional_fields = [ 'county', 'cityState', 'parcelNumber', 'earnestMoney', 'titleCo', 'escrowOfficer', 'agentName' ]
    optional_fields.each do |field|
      if analysis_data.key?(field)
        puts "  ✓ Found: #{field} = #{analysis_data[field] || 'null'}"
      end
    end

    # Validate amount/listingPrice for common extraction errors
    validate_amount_fields(analysis_data, errors, warnings, critical_errors)

    info[:top_level_fields] = {
      present: analysis_data.keys.select { |k| !analysis_data[k].nil? },
      missing_required: required_fields.select { |f| analysis_data[f].nil? || analysis_data[f].to_s.strip.empty? }
    }
  end

  def validate_amount_fields(analysis_data, errors, warnings, critical_errors)
    amount = analysis_data['amount']
    listing_price = analysis_data['listingPrice']
    address = analysis_data['address'] || ''

    # Extract potential address number from address field
    address_number_match = address.match(/^(\d+)/)
    address_number = address_number_match ? address_number_match[1].to_f : nil

    # Check if amount is suspiciously low (likely extraction error)
    if amount.is_a?(Numeric)
      if amount < 20_000
        critical_errors << "Amount (#{amount}) is suspiciously low for a real estate transaction (likely extraction error)"
        puts "  ❌ Amount is suspiciously low: #{amount}"
      elsif amount < 50_000
        warnings << "Amount (#{amount}) is unusually low for a real estate transaction"
        puts "  ⚠ Amount is unusually low: #{amount}"
      end

      # Check if amount matches address number (common extraction error)
      if address_number && (amount.to_i == address_number.to_i || (amount - address_number).abs < 1)
        critical_errors << "Amount (#{amount}) matches address number (#{address_number}) - likely extraction error where address was confused with purchase price"
        puts "  ❌ Amount matches address number: #{amount} == #{address_number}"
      end
    end

    # Check listing price similarly
    if listing_price.is_a?(Numeric)
      if listing_price < 20_000
        critical_errors << "Listing Price (#{listing_price}) is suspiciously low for a real estate transaction (likely extraction error)"
        puts "  ❌ Listing Price is suspiciously low: #{listing_price}"
      elsif listing_price < 50_000
        warnings << "Listing Price (#{listing_price}) is unusually low for a real estate transaction"
        puts "  ⚠ Listing Price is unusually low: #{listing_price}"
      end

      if address_number && (listing_price.to_i == address_number.to_i || (listing_price - address_number).abs < 1)
        critical_errors << "Listing Price (#{listing_price}) matches address number (#{address_number}) - likely extraction error where address was confused with purchase price"
        puts "  ❌ Listing Price matches address number: #{listing_price} == #{address_number}"
      end
    end

    # Check if amount and listing price are the same suspicious value
    if amount.is_a?(Numeric) && listing_price.is_a?(Numeric) && amount == listing_price && amount < 20_000
      critical_errors << "Amount and Listing Price both equal #{amount}, which is suspiciously low - likely both extracted incorrectly"
      puts "  ❌ Amount and Listing Price both suspiciously low: #{amount}"
    end
  end

  def validate_dates(analysis_data, errors, warnings, critical_errors, info)
    puts "\n2. Validating dates..."

    pend_date_str = analysis_data['pendDate']
    close_date_str = analysis_data['closeDate']

    pend_date = parse_date(pend_date_str) if pend_date_str
    close_date = parse_date(close_date_str) if close_date_str

    if pend_date_str && !pend_date
      critical_errors << "Invalid pendDate format: #{pend_date_str}"
      puts "  ❌ Invalid pendDate format: #{pend_date_str}"
    elsif pend_date
      puts "  ✓ Valid pendDate: #{pend_date_str} (#{pend_date})"
    end

    if close_date_str && !close_date
      critical_errors << "Invalid closeDate format: #{close_date_str}"
      puts "  ❌ Invalid closeDate format: #{close_date_str}"
    elsif close_date
      puts "  ✓ Valid closeDate: #{close_date_str} (#{close_date})"
    end

    if pend_date && close_date
      if close_date < pend_date
        critical_errors << "closeDate (#{close_date}) is before pendDate (#{pend_date})"
        puts "  ❌ closeDate is before pendDate"
      else
        days_between = (close_date - pend_date).to_i
        puts "  ✓ Date range: #{days_between} days between pendDate and closeDate"
        if days_between > 90
          warnings << "Unusually long period between pendDate and closeDate: #{days_between} days"
        end
      end
    end

    info[:dates] = {
      pend_date: pend_date,
      close_date: close_date,
      pend_date_str: pend_date_str,
      close_date_str: close_date_str
    }
  end

  def validate_forms(analysis_data, errors, warnings, critical_errors, info)
    puts "\n3. Validating forms structure..."

    forms = analysis_data['forms'] || []
    puts "  Found #{forms.length} form(s)"

    if forms.empty?
      warnings << "No forms found in analysis"
      puts "  ⚠ No forms found"
    end

    form_errors = []
    total_tasks = 0
    forms_with_tasks = 0
    tasks_with_dates = 0
    tasks_without_dates = 0

    forms.each_with_index do |form, idx|
      form_name = form['name'] || "Form #{idx + 1}"
      puts "\n  Form: #{form_name}"

      if form['name'].nil? || form['name'].strip.empty?
        form_errors << "Form #{idx + 1} missing 'name' field"
        puts "    ❌ Missing name"
      end

      tasks = form['tasks'] || []
      total_tasks += tasks.length
      forms_with_tasks += 1 if tasks.any?

      puts "    Tasks: #{tasks.length}"

      tasks.each_with_index do |task, task_idx|
        task_name = task['taskName'] || "Task #{task_idx + 1}"
        due_date = task['dueDate']

        if due_date.nil?
          tasks_without_dates += 1
          puts "      ⚠ Task '#{task_name}' has no dueDate"
        elsif due_date.is_a?(Hash)
          normalized = due_date['normalized']
          if normalized.present?
            parsed = parse_date(normalized)
            if parsed
              tasks_with_dates += 1
              puts "      ✓ Task '#{task_name}': #{normalized}"
            else
              form_errors << "Form '#{form_name}', task '#{task_name}' has invalid normalized date: #{normalized}"
              puts "      ❌ Invalid normalized date: #{normalized}"
            end
          elsif due_date['triggerEvent'] && due_date['offsetDays'] && due_date['offsetRule']
            tasks_without_dates += 1
            puts "      ⚠ Task '#{task_name}' has conditional but no normalized date"
          else
            tasks_without_dates += 1
            puts "      ⚠ Task '#{task_name}' has incomplete dueDate structure"
          end

          if due_date['triggerEvent'] && !due_date['offsetDays']
            form_errors << "Form '#{form_name}', task '#{task_name}' has triggerEvent but no offsetDays"
          end

          if due_date['offsetDays'] && !due_date['offsetRule']
            form_errors << "Form '#{form_name}', task '#{task_name}' has offsetDays but no offsetRule"
          end
        elsif due_date.is_a?(String)
          parsed = parse_date(due_date)
          if parsed
            tasks_with_dates += 1
            puts "      ✓ Task '#{task_name}': #{due_date}"
          else
            form_errors << "Form '#{form_name}', task '#{task_name}' has invalid date string: #{due_date}"
            puts "      ❌ Invalid date string: #{due_date}"
          end
        end
      end
    end

    errors.concat(form_errors)
    info[:forms] = {
      count: forms.length,
      total_tasks: total_tasks,
      forms_with_tasks: forms_with_tasks,
      tasks_with_dates: tasks_with_dates,
      tasks_without_dates: tasks_without_dates
    }

    if tasks_without_dates > 0
      warnings << "#{tasks_without_dates} task(s) without normalized dates"
    end
  end

  def validate_date_clauses(analysis_data, errors, warnings, critical_errors, info)
    puts "\n4. Validating date clauses..."

    date_clauses = analysis_data['dateClauses'] || []
    puts "  Found #{date_clauses.length} date clause(s)"

    clauses_with_dates = 0
    clauses_without_dates = 0
    clauses_with_conditional = 0
    clauses_with_conditional_unresolved = 0

    date_clauses.each_with_index do |clause, idx|
      clause_id = clause['id'] || "Clause #{idx + 1}"
      related_field = clause['relatedField'] || 'Unknown'
      source_form = clause['sourceForm'] || 'Unknown'

      if clause['normalized'].present?
        parsed = parse_date(clause['normalized'])
        if parsed
          clauses_with_dates += 1
          puts "  ✓ #{clause_id} (#{source_form} - #{related_field}): #{clause['normalized']}"
        else
          errors << "Date clause #{clause_id} has invalid normalized date: #{clause['normalized']}"
          puts "  ❌ Invalid normalized date: #{clause['normalized']}"
        end
      elsif clause['conditional'].present?
        clauses_with_conditional += 1
        cond = clause['conditional']
        if cond['normalized'].present?
          parsed = parse_date(cond['normalized'])
          if parsed
            clauses_with_dates += 1
            puts "  ✓ #{clause_id} (#{source_form} - #{related_field}): #{cond['normalized']} (conditional)"
          else
            errors << "Date clause #{clause_id} conditional has invalid normalized date: #{cond['normalized']}"
            puts "  ❌ Invalid conditional normalized date: #{cond['normalized']}"
          end
        else
          clauses_without_dates += 1
          clauses_with_conditional_unresolved += 1
          puts "  ⚠ #{clause_id} (#{source_form} - #{related_field}): conditional but unresolved"

          if cond['triggerEvent'] && cond['offsetDays'] && cond['offsetRule']
            puts "      Trigger: #{cond['triggerEvent']}, Offset: #{cond['offsetDays']} days, Rule: #{cond['offsetRule']}"
          else
            errors << "Date clause #{clause_id} has incomplete conditional structure"
          end
        end
      else
        clauses_without_dates += 1
        puts "  ⚠ #{clause_id} (#{source_form} - #{related_field}): no date or conditional"
      end

      if clause['relatedField'].nil? || clause['relatedField'].strip.empty?
        errors << "Date clause #{clause_id} missing relatedField"
      end

      if clause['sourceForm'].nil? || clause['sourceForm'].strip.empty?
        warnings << "Date clause #{clause_id} missing sourceForm"
      end
    end

    info[:date_clauses] = {
      count: date_clauses.length,
      with_dates: clauses_with_dates,
      without_dates: clauses_without_dates,
      with_conditional: clauses_with_conditional,
      conditional_unresolved: clauses_with_conditional_unresolved
    }

    if clauses_without_dates > 0
      warnings << "#{clauses_without_dates} date clause(s) without normalized dates"
    end
  end

  def validate_metadata(analysis_data, errors, warnings, critical_errors, info)
    puts "\n5. Validating metadata..."

    metadata = analysis_data['metadata'] || {}
    puts "  Processing method: #{metadata['processing_method'] || 'unknown'}"

    if metadata['processing_method'] == 'evidence_based_two_pass'
      puts "  ✓ Using evidence-based architecture"

      extracted_facts = metadata['extracted_facts'] || []
      puts "  Extracted facts: #{extracted_facts.length}"

      facts_with_evidence = extracted_facts.select { |f| (f[:evidence] || f['evidence'] || []).any? }
      puts "  Facts with evidence: #{facts_with_evidence.length}"

      if extracted_facts.any?
        facts_by_source = extracted_facts.group_by { |f| (f[:source] || f['source'] || 'unknown').to_s }
        facts_by_source.each do |source, facts|
          puts "    #{source}: #{facts.length} fact(s)"
        end

        facts_with_low_confidence = extracted_facts.select { |f| (f[:confidence] || f['confidence'] || 1.0) < 0.7 }
        if facts_with_low_confidence.any?
          warnings << "#{facts_with_low_confidence.length} fact(s) with confidence < 0.7"
        end
      end

      info[:metadata] = {
        processing_method: metadata['processing_method'],
        extracted_facts_count: extracted_facts.length,
        facts_with_evidence: facts_with_evidence.length
      }
    else
      warnings << "Not using evidence-based architecture (processing_method: #{metadata['processing_method']})"
    end
  end

  def validate_evidence_anchors(analysis_data, errors, warnings, critical_errors, info)
    puts "\n6. Validating evidence anchors..."

    metadata = analysis_data['metadata'] || {}
    extracted_facts = metadata['extracted_facts'] || []

    tier_a_count = 0
    tier_b_count = 0
    tier_c_count = 0
    anchors_without_page = 0
    anchors_without_quote = 0

    extracted_facts.each do |fact|
      evidence = fact[:evidence] || fact['evidence'] || []
      evidence.each do |anchor|
        anchor_hash = anchor.is_a?(Hash) ? anchor : anchor.to_h

        has_rects = (anchor_hash[:rects] || anchor_hash['rects'] || []).any?
        has_page = anchor_hash[:page] || anchor_hash['page']
        has_quote = anchor_hash[:quote] || anchor_hash['quote']

        if has_rects
          tier_a_count += 1
        elsif has_page
          tier_b_count += 1
        else
          tier_c_count += 1
        end

        anchors_without_page += 1 unless has_page
        anchors_without_quote += 1 unless has_quote
      end
    end

    total_anchors = tier_a_count + tier_b_count + tier_c_count
    puts "  Total evidence anchors: #{total_anchors}"
    puts "    Tier A (with bounding boxes): #{tier_a_count}"
    puts "    Tier B (page + quote): #{tier_b_count}"
    puts "    Tier C (anchor_id fallback): #{tier_c_count}"

    if anchors_without_page > 0
      warnings << "#{anchors_without_page} evidence anchor(s) missing page number"
    end

    if anchors_without_quote > 0
      warnings << "#{anchors_without_quote} evidence anchor(s) missing quote"
    end

    info[:evidence] = {
      total_anchors: total_anchors,
      tier_a: tier_a_count,
      tier_b: tier_b_count,
      tier_c: tier_c_count
    }
  end

  def validate_cross_field_consistency(analysis_data, errors, warnings, critical_errors, info)
    puts "\n7. Validating cross-field consistency..."

    pend_date_str = analysis_data['pendDate']
    close_date_str = analysis_data['closeDate']
    pend_date = parse_date(pend_date_str) if pend_date_str
    close_date = parse_date(close_date_str) if close_date_str

    forms = analysis_data['forms'] || []
    date_clauses = analysis_data['dateClauses'] || []

    inconsistent_dates = []

    forms.each do |form|
      tasks = form['tasks'] || []
      tasks.each do |task|
        due_date = task['dueDate']
        next unless due_date.is_a?(Hash)

        normalized = due_date['normalized']
        next unless normalized

        task_date = parse_date(normalized)
        next unless task_date

        if pend_date && task_date < pend_date
          inconsistent_dates << {
            type: 'task',
            form: form['name'],
            task: task['taskName'],
            date: normalized,
            issue: "Task date (#{normalized}) is before pendDate (#{pend_date_str})"
          }
        end

        if close_date && task_date > close_date
          inconsistent_dates << {
            type: 'task',
            form: form['name'],
            task: task['taskName'],
            date: normalized,
            issue: "Task date (#{normalized}) is after closeDate (#{close_date_str})"
          }
        end
      end
    end

    date_clauses.each do |clause|
      normalized = clause['normalized'] || clause.dig('conditional', 'normalized')
      next unless normalized

      clause_date = parse_date(normalized)
      next unless clause_date

      if pend_date && clause_date < pend_date
        inconsistent_dates << {
          type: 'date_clause',
          clause_id: clause['id'],
          related_field: clause['relatedField'],
          date: normalized,
          issue: "Date clause date (#{normalized}) is before pendDate (#{pend_date_str})"
        }
      end

      if close_date && clause_date > close_date
        inconsistent_dates << {
          type: 'date_clause',
          clause_id: clause['id'],
          related_field: clause['relatedField'],
          date: normalized,
          issue: "Date clause date (#{normalized}) is after closeDate (#{close_date_str})"
        }
      end
    end

    if inconsistent_dates.any?
      puts "  ⚠ Found #{inconsistent_dates.length} inconsistent date(s):"
      inconsistent_dates.each do |inc|
        warnings << inc[:issue]
        puts "    ⚠ #{inc[:issue]}"
      end
    else
      puts "  ✓ All dates are within valid range"
    end

    info[:cross_field] = {
      inconsistent_dates: inconsistent_dates.length
    }
  end

  def parse_date(date_str)
    return nil if date_str.nil? || date_str.strip.empty?

    if date_str.match?(/^\d{2}-\d{2}-\d{4}$/)
      Date.strptime(date_str, '%m-%d-%Y')
    elsif date_str.match?(/^\d{2}\/\d{2}\/\d{4}$/)
      Date.strptime(date_str, '%m/%d/%Y')
    else
      begin
        Date.parse(date_str)
      rescue
        nil
      end
    end
  end

  def print_validation_summary(result, file_path)
    puts "\n" + "="*80
    puts "=== VALIDATION SUMMARY: #{File.basename(file_path)} ==="
    puts "="*80

    if result[:valid]
      puts "✅ VALIDATION PASSED"
    else
      puts "❌ VALIDATION FAILED"
    end

    if result[:critical_errors]&.any?
      puts "\n❌ CRITICAL ERRORS (#{result[:critical_errors].length}):"
      result[:critical_errors].each { |e| puts "  - #{e}" }
    end

    if result[:errors]&.any?
      puts "\n⚠️  ERRORS (#{result[:errors].length}):"
      result[:errors].first(10).each { |e| puts "  - #{e}" }
      puts "  ... (#{result[:errors].length - 10} more)" if result[:errors].length > 10
    end

    if result[:warnings]&.any?
      puts "\n⚠️  WARNINGS (#{result[:warnings].length}):"
      result[:warnings].first(10).each { |w| puts "  - #{w}" }
      puts "  ... (#{result[:warnings].length - 10} more)" if result[:warnings].length > 10
    end

    if result[:info]
      puts "\n📊 INFO:"
      result[:info].each do |key, value|
        puts "  #{key}: #{value.inspect}"
      end
    end

    puts "="*80
  end

  def save_validation_results(all_results)
    FileUtils.mkdir_p(Rails.root.join('tmp'))

    output = []
    output << "="*80
    output << "ANALYSIS VALIDATION RESULTS"
    output << "Generated: #{Time.now.strftime('%Y-%m-%d %H:%M:%S')}"
    output << "="*80
    output << ""

    all_results.each do |file_path, result|
      output << "="*80
      output << "File: #{file_path}"
      output << "="*80
      output << ""

      if result[:valid]
        output << "✅ VALIDATION PASSED"
      else
        output << "❌ VALIDATION FAILED"
      end
      output << ""

      if result[:critical_errors]&.any?
        output << "CRITICAL ERRORS (#{result[:critical_errors].length}):"
        result[:critical_errors].each { |e| output << "  ❌ #{e}" }
        output << ""
      end

      if result[:errors]&.any?
        output << "ERRORS (#{result[:errors].length}):"
        result[:errors].each { |e| output << "  ⚠ #{e}" }
        output << ""
      end

      if result[:warnings]&.any?
        output << "WARNINGS (#{result[:warnings].length}):"
        result[:warnings].each { |w| output << "  ⚠ #{w}" }
        output << ""
      end

      if result[:info]
        output << "INFO:"
        result[:info].each do |key, value|
          output << "  #{key}: #{value.inspect}"
        end
        output << ""
      end

      output << ""
    end

    output << "="*80
    output << "End of validation results"
    output << "="*80

    begin
      File.write(output_file, output.join("\n"))
      puts "\n" + "="*80
      puts "✓ Validation results saved to: #{output_file}"
      puts "="*80
    rescue => e
      puts "\n⚠️  WARNING: Failed to save validation results: #{e.message}"
    end
  end
end
