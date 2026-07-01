namespace :evidence_engine do
  desc "Process all PSA PDFs in sample-psa folder and generate comparison reports"
  desc "Process single PSA: rake evidence_engine:process_sample_psas[pdf_name]"
  task :process_sample_psas, [ :pdf_name ] => :environment do |_t, args|
    require "json"
    require "fileutils"
    require "time"

    # Require test bed support files (not autoloaded from lib/tasks/support/)
    require_relative "support/ground_truth_csv_parser"
    require_relative "support/date_ground_truth_validator"

    puts "=" * 80
    if args[:pdf_name]
      puts "Evidence Engine Test Bed - Processing Single PSA: #{args[:pdf_name]}"
    else
      puts "Evidence Engine Test Bed - Processing Sample PSA PDFs"
    end
    puts "=" * 80
    puts ""
    puts "Usage: rake evidence_engine:process_sample_psas[pdf_name] to process a single PDF"
    puts ""

    # Configuration
    sample_psa_dir = Rails.root.join("ai-files", "sample-psa")
    output_dir = Rails.root.join("tmp", "evidence_engine_comparison")
    FileUtils.mkdir_p(output_dir)

    # Find PDF files - filter by name if provided
    all_pdf_files = Dir.glob(File.join(sample_psa_dir, "*.pdf"))

    if args[:pdf_name]
      # Process single PDF if name provided
      pdf_files = all_pdf_files.select { |f| File.basename(f, ".pdf").downcase.include?(args[:pdf_name].downcase) }
      if pdf_files.empty?
        puts "❌ No PDF found matching: #{args[:pdf_name]}"
        puts "Available PDFs:"
        all_pdf_files.each { |f| puts "  - #{File.basename(f)}" }
        exit 1
      end
      puts "Processing single PDF: #{File.basename(pdf_files.first)}"
    else
      pdf_files = all_pdf_files
    end

    if pdf_files.empty?
      puts "❌ No PDF files found in #{sample_psa_dir}"
      exit 1
    end

    puts "Found #{pdf_files.length} PDF file(s):"
    pdf_files.each { |f| puts "  - #{File.basename(f)}" }
    puts ""

    # Initialize services
    extraction_service = DocumentExtractionService.new
    ai_service = Ai::AiService.new
    csv_parser = Tasks::Support::GroundTruthCsvParser.new

    # Load CSV files
    csv_files = csv_parser.load_csv_files(sample_psa_dir)
    puts "Found #{csv_files.length} CSV file(s) for ground truth validation" if csv_files.any?
    puts ""

    # Process each PDF
    results = []
    pdf_files.each_with_index do |pdf_path, index|
      pdf_name = File.basename(pdf_path, ".pdf")
      puts "=" * 80
      puts "[#{index + 1}/#{pdf_files.length}] Processing: #{pdf_name}"
      puts "=" * 80

      begin
        # Step 1: Extract text from PDF
        puts "\n--- Step 1: Extracting text from PDF ---"
        pdf_file = File.open(pdf_path, "rb")
        extraction_result = extraction_service.extract_text(pdf_file)
        pdf_file.close

        unless extraction_result[:text].present?
          puts "❌ Failed to extract text from PDF"
          results << {
            pdf_name: pdf_name,
            pdf_path: pdf_path,
            status: "failed",
            error: "Text extraction failed",
            timestamp: Time.current.iso8601
          }
          next
        end

        extracted_text = extraction_result[:text]
        extraction_method = extraction_result[:method] || "unknown"
        is_scanned = extraction_result[:scanned] || false

        puts "✓ Extracted #{extracted_text.length} characters"
        puts "  Method: #{extraction_method}"
        puts "  Scanned: #{is_scanned}"

        # Save extracted text
        text_output_path = File.join(output_dir, "#{pdf_name}_extracted_text.txt")
        File.write(text_output_path, extracted_text)
        puts "  Saved to: #{text_output_path}"

        # Step 2: Process with evidence engine
        puts "\n--- Step 2: Processing with Evidence Engine ---"
        metadata = {
          "transaction_category" => "PSA",
          "use_evidence_based_processing" => true,
          "scanned" => is_scanned,
          "pdf_path" => pdf_path,
          "extraction_method" => extraction_method
        }

        start_time = Time.now
        analysis_result = ai_service.analyze_text_content(extracted_text, metadata)
        end_time = Time.now
        processing_duration = (end_time - start_time).round(2)

        puts "✓ Processing completed in #{processing_duration} seconds"

        # Step 2.5: Validate against CSV ground truth (if available)
        date_ground_truth_validation = nil
        begin
          csv_path = csv_parser.pair_csv_with_pdf(pdf_path, csv_files)
          if csv_path && File.exist?(csv_path)
            puts "\n--- Step 2.5: Validating against CSV Ground Truth ---"
            puts "  CSV file: #{File.basename(csv_path)}"
            ground_truth = csv_parser.parse_csv(csv_path)
            if ground_truth.any?
              puts "  Found #{ground_truth.length} ground truth entries"
              validator = Tasks::Support::DateGroundTruthValidator.new
              date_ground_truth_validation = validator.validate_analysis_against_ground_truth(
                analysis_result,
                ground_truth
              )
              metrics_data = date_ground_truth_validation[:metrics]
              puts "✓ Ground truth validation completed"
              puts "  Accuracy: #{metrics_data[:accuracy_rate]}%"
              puts "  Matches: #{metrics_data[:matches_count]}"
              puts "  Mismatches: #{metrics_data[:mismatches_count]}"
              puts "  Missing tasks: #{metrics_data[:missing_tasks_count]}"
            else
              puts "⚠ No ground truth entries found in CSV"
            end
          else
            puts "\n--- Step 2.5: No CSV ground truth file found ---"
            if csv_files.any?
              puts "  Available CSV files:"
              csv_files.each { |f| puts "    - #{File.basename(f)}" }
            end
          end
        rescue => e
          puts "\n⚠ Error during CSV ground truth validation: #{e.message}"
          Rails.logger.warn("CSV ground truth validation failed for #{pdf_name}: #{e.message}")
          Rails.logger.warn(e.backtrace.first(3).join("\n"))
        end

        # Step 3: Extract key metrics
        puts "\n--- Step 3: Extracting Metrics ---"
        metrics = extract_metrics(analysis_result, extracted_text, date_ground_truth_validation)
        metrics.each do |key, value|
          puts "  #{key}: #{value}"
        end

        # Step 4: Save results
        result_data = {
          pdf_name: pdf_name,
          pdf_path: pdf_path,
          status: "success",
          timestamp: Time.current.iso8601,
          processing_duration: processing_duration,
          extraction: {
            method: extraction_method,
            scanned: is_scanned,
            text_length: extracted_text.length,
            text_path: text_output_path
          },
          metrics: metrics,
          analysis: analysis_result,
          date_ground_truth_validation: date_ground_truth_validation
        }

        # Save full analysis result
        analysis_output_path = File.join(output_dir, "#{pdf_name}_analysis.json")
        File.write(analysis_output_path, JSON.pretty_generate(analysis_result))
        puts "\n✓ Full analysis saved to: #{analysis_output_path}"

        # Save summary
        summary_output_path = File.join(output_dir, "#{pdf_name}_summary.json")
        File.write(summary_output_path, JSON.pretty_generate(result_data))
        puts "✓ Summary saved to: #{summary_output_path}"

        results << result_data

        puts "\n✓ Successfully processed #{pdf_name}"
        puts ""

      rescue => e
        puts "\n❌ Error processing #{pdf_name}: #{e.message}"
        puts e.backtrace.first(5).join("\n")

        results << {
          pdf_name: pdf_name,
          pdf_path: pdf_path,
          status: "error",
          error: e.message,
          backtrace: e.backtrace.first(10),
          timestamp: Time.current.iso8601
        }
      end
    end

    # Step 5: Generate comparison report
    puts "=" * 80
    puts "Generating Comparison Report"
    puts "=" * 80

    comparison_report = generate_comparison_report(results)
    # Sanitize NaN and Infinity values before JSON serialization
    comparison_report = sanitize_for_json(comparison_report)
    report_path = File.join(output_dir, "comparison_report.json")
    File.write(report_path, JSON.pretty_generate(comparison_report))
    puts "✓ Comparison report saved to: #{report_path}"

    # Generate human-readable summary
    summary_report = generate_summary_report(results, comparison_report)
    summary_path = File.join(output_dir, "comparison_summary.txt")
    File.write(summary_path, summary_report)
    puts "✓ Summary report saved to: #{summary_path}"

    # Print summary to console
    puts "\n" + "=" * 80
    puts "COMPARISON SUMMARY"
    puts "=" * 80
    puts summary_report

    puts "\n" + "=" * 80
    puts "Processing Complete!"
    puts "=" * 80
    puts "Results directory: #{output_dir}"
    puts "Total PDFs processed: #{results.count { |r| r[:status] == 'success' }}/#{pdf_files.length}"
    puts ""
  end

  private

  def extract_metrics(analysis_result, extracted_text, date_ground_truth_validation = nil)
    metrics = {}

    # Primary facts
    metrics["pendDate"] = analysis_result["pendDate"]
    metrics["closeDate"] = analysis_result["closeDate"]
    metrics["address"] = analysis_result["address"]
    metrics["county"] = analysis_result["county"]
    metrics["cityState"] = analysis_result["cityState"]
    metrics["amount"] = analysis_result["amount"]
    metrics["earnestMoney"] = analysis_result["earnestMoney"]
    metrics["titleCo"] = analysis_result["titleCo"]

    # Forms detection
    forms = analysis_result["forms"] || []
    metrics["forms_detected"] = forms.length
    metrics["form_codes"] = forms.map { |f| f["form_code"] || f["name"]&.match(/(\d+[A-Z]*)/i)&.[](1) }.compact.uniq

    # Date clauses
    date_clauses = analysis_result["dateClauses"] || []
    metrics["date_clauses_total"] = date_clauses.length
    metrics["date_clauses_resolved"] = date_clauses.count { |c| c["normalized"] && !c["normalized"].to_s.strip.empty? }
    metrics["date_clauses_unresolved"] = metrics["date_clauses_total"] - metrics["date_clauses_resolved"]

    # Tasks from forms
    total_tasks = forms.sum { |f| (f["tasks"] || []).length }
    metrics["total_tasks"] = total_tasks
    tasks_resolved = forms.sum do |f|
      (f["tasks"] || []).count { |t| t.dig("dueDate", "normalized") && !t.dig("dueDate", "normalized").to_s.strip.empty? }
    end
    metrics["tasks_resolved"] = tasks_resolved
    metrics["tasks_unresolved"] = total_tasks - tasks_resolved

    # Evidence coverage
    metadata = analysis_result["metadata"] || {}
    extracted_facts = metadata["extracted_facts"] || []
    metrics["total_facts"] = extracted_facts.length
    facts_with_evidence = extracted_facts.count { |f| (f[:evidence] || f["evidence"] || []).any? }
    metrics["facts_with_evidence"] = facts_with_evidence
    metrics["evidence_coverage"] = if extracted_facts.length > 0
      coverage = ((facts_with_evidence.to_f / extracted_facts.length) * 100).round(1)
      (coverage.is_a?(Float) && (coverage.nan? || coverage.infinite?)) ? 0.0 : coverage
    else
      0.0
    end

    # Hierarchy v2 integration
    tasks_with_hierarchy = forms.sum do |f|
      (f["tasks"] || []).count { |t| t["wbs"] || t["hierarchy_level"] || t["ui_level"] || t["rule_id"] }
    end
    metrics["tasks_with_hierarchy"] = tasks_with_hierarchy
    metrics["hierarchy_coverage"] = if total_tasks > 0
      coverage = ((tasks_with_hierarchy.to_f / total_tasks) * 100).round(1)
      (coverage.is_a?(Float) && (coverage.nan? || coverage.infinite?)) ? 0.0 : coverage
    else
      0.0
    end

    # Text statistics
    metrics["extracted_text_length"] = extracted_text.length
    metrics["extracted_text_lines"] = extracted_text.lines.count

    # Confidence scores
    confidence_scores = metadata["confidence_scores"] || {}
    metrics["confidence_scores"] = confidence_scores

    # Date validation results (from evidence-based processor)
    date_validation = metadata["date_validation"] || {}
    if date_validation.any?
      metrics["date_validation"] = {
        "evidence_verified_count" => (date_validation["evidence_verified"] || date_validation[:evidence_verified] || []).length,
        "evidence_not_found_count" => (date_validation["evidence_not_found"] || date_validation[:evidence_not_found] || []).length,
        "chronological_errors_count" => (date_validation["chronological_errors"] || date_validation[:chronological_errors] || []).length,
        "chronological_warnings_count" => (date_validation["chronological_warnings"] || date_validation[:chronological_warnings] || []).length,
        "unresolved_diagnostics_count" => (date_validation["unresolved_diagnostics"] || date_validation[:unresolved_diagnostics] || []).length,
        "date_range_warnings_count" => (date_validation["date_range_warnings"] || date_validation[:date_range_warnings] || []).length
      }
    end

    # Date ground truth validation results (from CSV)
    if date_ground_truth_validation
      validation_metrics = date_ground_truth_validation[:metrics]
      # Sanitize NaN and Infinity values for JSON serialization
      accuracy_rate = validation_metrics[:accuracy_rate]
      accuracy_rate = 0.0 if (accuracy_rate.is_a?(Float) && (accuracy_rate.nan? || accuracy_rate.infinite?)) || accuracy_rate.nil?

      avg_diff = validation_metrics[:average_date_difference_days]
      avg_diff = 0.0 if (avg_diff.is_a?(Float) && (avg_diff.nan? || avg_diff.infinite?)) || avg_diff.nil?

      metrics["date_ground_truth_validation"] = {
        "accuracy_rate" => accuracy_rate,
        "matches_count" => validation_metrics[:matches_count] || 0,
        "mismatches_count" => validation_metrics[:mismatches_count] || 0,
        "missing_tasks_count" => validation_metrics[:missing_tasks_count] || 0,
        "total_validated" => validation_metrics[:total_validated] || 0,
        "average_date_difference_days" => avg_diff
      }
    end

    metrics
  end

  def generate_comparison_report(results)
    successful_results = results.select { |r| r[:status] == "success" }

    {
      generated_at: Time.current.iso8601,
      total_pdfs: results.length,
      successful: successful_results.length,
      failed: results.count { |r| r[:status] != "success" },
      results: results,
      aggregate_metrics: calculate_aggregate_metrics(successful_results),
      field_extraction_stats: calculate_field_extraction_stats(successful_results),
      form_detection_stats: calculate_form_detection_stats(successful_results),
      date_resolution_stats: calculate_date_resolution_stats(successful_results),
      date_validation_stats: calculate_date_validation_stats(successful_results),
      date_ground_truth_validation_stats: calculate_date_ground_truth_validation_stats(successful_results),
      evidence_coverage_stats: calculate_evidence_coverage_stats(successful_results)
    }
  end

  def calculate_aggregate_metrics(results)
    return {} if results.empty?

    {
      avg_processing_duration: begin
        val = (results.sum { |r| r[:processing_duration] || 0 } / results.length.to_f).round(2)
        (val.is_a?(Float) && (val.nan? || val.infinite?)) ? 0.0 : val
      end,
      avg_text_length: begin
        val = (results.sum { |r| r.dig(:extraction, :text_length) || 0 } / results.length.to_f).round(0)
        (val.is_a?(Float) && (val.nan? || val.infinite?)) ? 0 : val
      end,
      avg_forms_detected: begin
        val = (results.sum { |r| r.dig(:metrics, "forms_detected") || 0 } / results.length.to_f).round(1)
        (val.is_a?(Float) && (val.nan? || val.infinite?)) ? 0.0 : val
      end,
      avg_tasks_per_document: begin
        val = (results.sum { |r| r.dig(:metrics, "total_tasks") || 0 } / results.length.to_f).round(1)
        (val.is_a?(Float) && (val.nan? || val.infinite?)) ? 0.0 : val
      end,
      avg_evidence_coverage: begin
        val = (results.sum { |r| r.dig(:metrics, "evidence_coverage") || 0 } / results.length.to_f).round(1)
        (val.is_a?(Float) && (val.nan? || val.infinite?)) ? 0.0 : val
      end
    }
  end

  def calculate_field_extraction_stats(results)
    fields = [ "pendDate", "closeDate", "address", "county", "cityState", "amount", "earnestMoney", "titleCo" ]

    stats = {}
    fields.each do |field|
      extracted_count = results.count { |r| r.dig(:metrics, field).present? }
      stats[field] = {
        extracted: extracted_count,
        missing: results.length - extracted_count,
        extraction_rate: begin
          rate = results.length > 0 ? ((extracted_count.to_f / results.length) * 100).round(1) : 0.0
          (rate.is_a?(Float) && (rate.nan? || rate.infinite?)) ? 0.0 : rate
        end
      }
    end

    stats
  end

  def calculate_form_detection_stats(results)
    all_form_codes = results.flat_map { |r| r.dig(:metrics, "form_codes") || [] }.uniq

    form_counts = {}
    all_form_codes.each do |form_code|
      count = results.count { |r| (r.dig(:metrics, "form_codes") || []).include?(form_code) }
      form_counts[form_code] = {
        detected_in: count,
        detection_rate: begin
          rate = results.length > 0 ? ((count.to_f / results.length) * 100).round(1) : 0.0
          (rate.is_a?(Float) && (rate.nan? || rate.infinite?)) ? 0.0 : rate
        end
      }
    end

    {
      unique_forms_detected: all_form_codes.length,
      form_detection_rates: form_counts
    }
  end

  def calculate_date_resolution_stats(results)
    total_resolved = results.sum { |r| r.dig(:metrics, "date_clauses_resolved") || 0 }
    total_unresolved = results.sum { |r| r.dig(:metrics, "date_clauses_unresolved") || 0 }
    total_tasks_resolved = results.sum { |r| r.dig(:metrics, "tasks_resolved") || 0 }
    total_tasks_unresolved = results.sum { |r| r.dig(:metrics, "tasks_unresolved") || 0 }

    total_dates = total_resolved + total_unresolved
    total_all_tasks = total_tasks_resolved + total_tasks_unresolved

    {
      date_clauses: {
        total: total_dates,
        resolved: total_resolved,
        unresolved: total_unresolved,
        resolution_rate: begin
          rate = total_dates > 0 ? ((total_resolved.to_f / total_dates) * 100).round(1) : 0.0
          (rate.is_a?(Float) && (rate.nan? || rate.infinite?)) ? 0.0 : rate
        end
      },
      tasks: {
        total: total_all_tasks,
        resolved: total_tasks_resolved,
        unresolved: total_tasks_unresolved,
        resolution_rate: begin
          rate = total_all_tasks > 0 ? ((total_tasks_resolved.to_f / total_all_tasks) * 100).round(1) : 0.0
          (rate.is_a?(Float) && (rate.nan? || rate.infinite?)) ? 0.0 : rate
        end
      }
    }
  end

  def calculate_evidence_coverage_stats(results)
    total_facts = results.sum { |r| r.dig(:metrics, "total_facts") || 0 }
    facts_with_evidence = results.sum { |r| r.dig(:metrics, "facts_with_evidence") || 0 }

    {
      total_facts: total_facts,
      facts_with_evidence: facts_with_evidence,
      overall_coverage: begin
        coverage = total_facts > 0 ? ((facts_with_evidence.to_f / total_facts) * 100).round(1) : 0.0
        (coverage.is_a?(Float) && (coverage.nan? || coverage.infinite?)) ? 0.0 : coverage
      end,
      avg_coverage_per_document: begin
        coverage = (results.sum { |r| r.dig(:metrics, "evidence_coverage") || 0 } / results.length.to_f).round(1)
        (coverage.is_a?(Float) && (coverage.nan? || coverage.infinite?)) ? 0.0 : coverage
      end
    }
  end

  def calculate_date_validation_stats(results)
    total_evidence_verified = results.sum { |r| r.dig(:metrics, "date_validation", "evidence_verified_count") || 0 }
    total_evidence_not_found = results.sum { |r| r.dig(:metrics, "date_validation", "evidence_not_found_count") || 0 }
    total_chronological_errors = results.sum { |r| r.dig(:metrics, "date_validation", "chronological_errors_count") || 0 }
    total_chronological_warnings = results.sum { |r| r.dig(:metrics, "date_validation", "chronological_warnings_count") || 0 }
    total_unresolved_diagnostics = results.sum { |r| r.dig(:metrics, "date_validation", "unresolved_diagnostics_count") || 0 }
    total_date_range_warnings = results.sum { |r| r.dig(:metrics, "date_validation", "date_range_warnings_count") || 0 }

    total_validated_dates = total_evidence_verified + total_evidence_not_found

    {
      evidence_verification: {
        verified: total_evidence_verified,
        not_found: total_evidence_not_found,
        total_validated: total_validated_dates,
        verification_rate: begin
          rate = total_validated_dates > 0 ? ((total_evidence_verified.to_f / total_validated_dates) * 100).round(1) : 0.0
          (rate.is_a?(Float) && (rate.nan? || rate.infinite?)) ? 0.0 : rate
        end
      },
      chronological_validation: {
        errors: total_chronological_errors,
        warnings: total_chronological_warnings
      },
      unresolved_diagnostics: {
        total: total_unresolved_diagnostics
      },
      date_range_validation: {
        warnings: total_date_range_warnings
      }
    }
  end

  def calculate_date_ground_truth_validation_stats(results)
    results_with_validation = results.select { |r| r[:date_ground_truth_validation] }

    return {} if results_with_validation.empty?

    total_matches = results_with_validation.sum { |r| r.dig(:date_ground_truth_validation, :metrics, :matches_count) || 0 }
    total_mismatches = results_with_validation.sum { |r| r.dig(:date_ground_truth_validation, :metrics, :mismatches_count) || 0 }
    total_missing = results_with_validation.sum { |r| r.dig(:date_ground_truth_validation, :metrics, :missing_tasks_count) || 0 }
    total_validated = results_with_validation.sum { |r| r.dig(:date_ground_truth_validation, :metrics, :total_validated) || 0 }
    total_ground_truth_entries = results_with_validation.sum { |r| r.dig(:date_ground_truth_validation, :total_ground_truth_entries) || 0 }

    accuracy_rates = results_with_validation.map { |r| r.dig(:date_ground_truth_validation, :metrics, :accuracy_rate) || 0.0 }.compact.reject { |r| r.is_a?(Float) && (r.nan? || r.infinite?) }
    avg_accuracy = accuracy_rates.any? ? (accuracy_rates.sum / accuracy_rates.length).round(1) : 0.0

    overall_rate = if total_validated > 0
      rate = ((total_matches.to_f / total_validated) * 100).round(1)
      (rate.is_a?(Float) && (rate.nan? || rate.infinite?)) ? 0.0 : rate
    else
      0.0
    end

    {
      documents_with_validation: results_with_validation.length,
      total_ground_truth_entries: total_ground_truth_entries,
      total_matches: total_matches,
      total_mismatches: total_mismatches,
      total_missing_tasks: total_missing,
      total_validated: total_validated,
      average_accuracy_rate: avg_accuracy,
      overall_accuracy_rate: overall_rate
    }
  end

  def generate_summary_report(results, comparison_report)
    report = []
    report << "=" * 80
    report << "EVIDENCE ENGINE COMPARISON REPORT"
    report << "=" * 80
    report << "Generated: #{Time.current.strftime('%Y-%m-%d %H:%M:%S')}"
    report << ""

    # Overview
    report << "OVERVIEW"
    report << "-" * 80
    report << "Total PDFs processed: #{comparison_report[:total_pdfs]}"
    report << "Successful: #{comparison_report[:successful]}"
    report << "Failed: #{comparison_report[:failed]}"
    report << ""

    # Aggregate metrics
    agg = comparison_report[:aggregate_metrics]
    report << "AGGREGATE METRICS"
    report << "-" * 80
    report << "Average processing duration: #{agg[:avg_processing_duration]}s"
    report << "Average text length: #{agg[:avg_text_length]} characters"
    report << "Average forms detected: #{agg[:avg_forms_detected]}"
    report << "Average tasks per document: #{agg[:avg_tasks_per_document]}"
    report << "Average evidence coverage: #{agg[:avg_evidence_coverage]}%"
    report << ""

    # Field extraction stats
    report << "FIELD EXTRACTION STATISTICS"
    report << "-" * 80
    field_stats = comparison_report[:field_extraction_stats]
    field_stats.each do |field, stats|
      report << "#{field}:"
      report << "  Extracted: #{stats[:extracted]}/#{comparison_report[:successful]} (#{stats[:extraction_rate]}%)"
      report << "  Missing: #{stats[:missing]}"
    end
    report << ""

    # Form detection stats
    report << "FORM DETECTION STATISTICS"
    report << "-" * 80
    form_stats = comparison_report[:form_detection_stats]
    report << "Unique forms detected: #{form_stats[:unique_forms_detected]}"
    report << ""
    report << "Form detection rates:"
    form_stats[:form_detection_rates].sort_by { |_, v| -v[:detection_rate] }.each do |form_code, stats|
      report << "  Form #{form_code}: #{stats[:detected_in]}/#{comparison_report[:successful]} (#{stats[:detection_rate]}%)"
    end
    report << ""

    # Date resolution stats
    report << "DATE RESOLUTION STATISTICS"
    report << "-" * 80
    date_stats = comparison_report[:date_resolution_stats]
    report << "Date Clauses:"
    report << "  Total: #{date_stats[:date_clauses][:total]}"
    report << "  Resolved: #{date_stats[:date_clauses][:resolved]} (#{date_stats[:date_clauses][:resolution_rate]}%)"
    report << "  Unresolved: #{date_stats[:date_clauses][:unresolved]}"
    report << ""
    report << "Tasks:"
    report << "  Total: #{date_stats[:tasks][:total]}"
    report << "  Resolved: #{date_stats[:tasks][:resolved]} (#{date_stats[:tasks][:resolution_rate]}%)"
    report << "  Unresolved: #{date_stats[:tasks][:unresolved]}"
    report << ""

    # Evidence coverage
    report << "EVIDENCE COVERAGE STATISTICS"
    report << "-" * 80
    evidence_stats = comparison_report[:evidence_coverage_stats]
    report << "Total facts: #{evidence_stats[:total_facts]}"
    report << "Facts with evidence: #{evidence_stats[:facts_with_evidence]}"
    report << "Overall coverage: #{evidence_stats[:overall_coverage]}%"
    report << "Average coverage per document: #{evidence_stats[:avg_coverage_per_document]}%"
    report << ""

    # Date validation stats
    report << "DATE VALIDATION STATISTICS"
    report << "-" * 80
    date_validation_stats = comparison_report[:date_validation_stats] || {}

    if date_validation_stats[:evidence_verification]
      ev = date_validation_stats[:evidence_verification]
      report << "Evidence Verification:"
      report << "  Dates verified in text: #{ev[:verified]}"
      report << "  Dates not found in text: #{ev[:not_found]}"
      report << "  Total validated: #{ev[:total_validated]}"
      report << "  Verification rate: #{ev[:verification_rate]}%"
      report << ""
    end

    if date_validation_stats[:chronological_validation]
      cv = date_validation_stats[:chronological_validation]
      report << "Chronological Validation:"
      report << "  Errors: #{cv[:errors]}"
      report << "  Warnings: #{cv[:warnings]}"
      report << ""
    end

    if date_validation_stats[:unresolved_diagnostics]
      ud = date_validation_stats[:unresolved_diagnostics]
      report << "Unresolved Date Diagnostics:"
      report << "  Total unresolved dates: #{ud[:total]}"
      report << ""
    end

    if date_validation_stats[:date_range_validation]
      drv = date_validation_stats[:date_range_validation]
      report << "Date Range Validation:"
      report << "  Warnings: #{drv[:warnings]}"
      report << ""
    end

    # Date ground truth validation stats
    date_gt_stats = comparison_report[:date_ground_truth_validation_stats] || {}
    if date_gt_stats.any?
      report << "DATE GROUND TRUTH VALIDATION"
      report << "-" * 80
      report << "Documents with CSV validation: #{date_gt_stats[:documents_with_validation]}"
      report << "Total ground truth entries: #{date_gt_stats[:total_ground_truth_entries]}"
      report << "Total matches: #{date_gt_stats[:total_matches]}"
      report << "Total mismatches: #{date_gt_stats[:total_mismatches]}"
      report << "Total missing tasks: #{date_gt_stats[:total_missing_tasks]}"
      report << "Total validated: #{date_gt_stats[:total_validated]}"
      report << "Average accuracy rate: #{date_gt_stats[:average_accuracy_rate]}%"
      report << "Overall accuracy rate: #{date_gt_stats[:overall_accuracy_rate]}%"
      report << ""
    end

    # Per-document summary
    report << "PER-DOCUMENT SUMMARY"
    report << "-" * 80
    results.each do |result|
      next unless result[:status] == "success"

      report << "#{result[:pdf_name]}:"
      report << "  Processing time: #{result[:processing_duration]}s"
      report << "  Forms detected: #{result.dig(:metrics, 'forms_detected')}"
      report << "  Tasks: #{result.dig(:metrics, 'total_tasks')} (resolved: #{result.dig(:metrics, 'tasks_resolved')})"
      report << "  Evidence coverage: #{result.dig(:metrics, 'evidence_coverage')}%"

      # Date validation summary (evidence-based)
      date_val = result.dig(:metrics, "date_validation")
      if date_val
        report << "  Date Validation (Evidence):"
        report << "    Verified in text: #{date_val['evidence_verified_count'] || 0}"
        report << "    Not found in text: #{date_val['evidence_not_found_count'] || 0}"
        report << "    Chronological errors: #{date_val['chronological_errors_count'] || 0}"
        report << "    Chronological warnings: #{date_val['chronological_warnings_count'] || 0}"
        report << "    Unresolved diagnostics: #{date_val['unresolved_diagnostics_count'] || 0}"
        report << "    Date range warnings: #{date_val['date_range_warnings_count'] || 0}"
      end

      # Date ground truth validation summary
      date_gt_val = result.dig(:metrics, "date_ground_truth_validation")
      if date_gt_val
        report << "  Date Validation (Ground Truth):"
        report << "    Accuracy: #{date_gt_val['accuracy_rate']}%"
        report << "    Matches: #{date_gt_val['matches_count']}"
        report << "    Mismatches: #{date_gt_val['mismatches_count']}"

        # Show mismatch debug information if available
        mismatches = date_gt_val["validation_results"]&.select { |r| r["status"] == "mismatch" } || []
        if mismatches.any?
          report << ""
          report << "    Mismatch Details:"
          mismatches.first(5).each do |mismatch|  # Show first 5 mismatches
            if mismatch["mismatch_debug"]
              debug = mismatch["mismatch_debug"]
              report << "      Task: #{mismatch['task_name'] || mismatch['deadline_key']}"
              report << "        Expected: #{mismatch['expected_date']} | Got: #{mismatch['extracted_date']} (#{mismatch['date_difference_days']} days off)"
              if debug["computed_path"]
                cp = debug["computed_path"]
                report << "        Trigger used: #{cp['trigger_used'] || 'unknown'}"
                report << "        Rule used: #{cp['rule_used'] || 'unknown'}"
              end
              if debug["expected_path_hint"]
                eph = debug["expected_path_hint"]
                report << "        Expected trigger: #{eph['trigger_expected']}"
                report << "        Expected rule: #{eph['rule_expected']}"
              end
              report << ""
            end
          end
          report << "    (Showing first 5 mismatches - see comparison_report.json for full details)"
        end
        report << "    Missing tasks: #{date_gt_val['missing_tasks_count']}"
        report << "    Avg date difference: #{date_gt_val['average_date_difference_days']} days"
      end

      # Key fields
      key_fields = [ "pendDate", "closeDate", "address", "amount", "earnestMoney" ]
      missing_fields = key_fields.reject { |f| result.dig(:metrics, f).present? }
      if missing_fields.any?
        report << "  Missing fields: #{missing_fields.join(', ')}"
      end
      report << ""
    end

    report << "=" * 80
    report.join("\n")
  end

  def sanitize_for_json(obj)
    case obj
    when Hash
      obj.transform_values { |v| sanitize_for_json(v) }
    when Array
      obj.map { |v| sanitize_for_json(v) }
    when Float
      if obj.is_a?(Float) && (obj.nan? || obj.infinite?)
        0.0
      else
        obj
      end
    else
      obj
    end
  end
end
