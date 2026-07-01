module Ai
  class DateImprovementAnalyzer
    def analyze_validation_results(validation_results)
      return empty_analysis if validation_results.nil? || validation_results.empty?

      results = validation_results[:validation_results] || []
      return empty_analysis if results.empty?

      issues = categorize_issues(results)
      patterns = identify_patterns(issues)
      recommendations = generate_recommendations(patterns, issues, results)

      {
        total_issues: issues.length,
        issues_by_category: group_issues_by_category(issues),
        patterns: patterns,
        recommendations: recommendations,
        priority_issues: identify_priority_issues(issues),
        date_calculation_analysis: analyze_date_calculations(results)
      }
    end

    private

    def categorize_issues(validation_results)
      issues = []

      validation_results.each do |result|
        next if result[:status] == "match"

        issue = {
          task_name: result[:task_name],
          form_reference: result[:form_reference],
          status: result[:status],
          category: result[:discrepancy_category],
          date_difference: result[:date_difference_days],
          start_trigger: result[:start_trigger]
        }

        case result[:status]
        when "mismatch"
          issue[:type] = "date_mismatch"
          issue[:severity] = calculate_mismatch_severity(result[:date_difference_days])
        when "missing"
          if result[:discrepancy_category] == "missing_task"
            issue[:type] = "missing_task"
            issue[:severity] = "high"
          else
            issue[:type] = "missing_date"
            issue[:severity] = "medium"
          end
        end

        issues << issue
      end

      issues
    end

    def calculate_mismatch_severity(difference_days)
      return "low" if difference_days.nil?

      case difference_days
      when 0
        "none"
      when 1
        "low"
      when 2..5
        "medium"
      else
        "high"
      end
    end

    def identify_patterns(issues)
      patterns = {
        date_format_issues: [],
        trigger_detection_issues: [],
        form_matching_issues: [],
        date_calculation_issues: []
      }

      issues.each do |issue|
        # Date format issues - mismatches where dates are close but don't match exactly
        if issue[:type] == "date_mismatch" && issue[:date_difference] && issue[:date_difference] <= 1
          patterns[:date_format_issues] << issue
        end

        # Trigger detection issues - missing tasks with event-driven triggers
        if issue[:type] == "missing_task" && issue[:start_trigger] && !issue[:start_trigger].downcase.include?("mutual acceptance")
          patterns[:trigger_detection_issues] << issue
        end

        # Form matching issues - tasks that couldn't be matched to ground truth
        if issue[:form_reference].present? && issue[:status] == "missing"
          patterns[:form_matching_issues] << issue
        end

        # Date calculation issues - larger date differences
        if issue[:type] == "date_mismatch" && issue[:date_difference] && issue[:date_difference] > 5
          patterns[:date_calculation_issues] << issue
        end
      end

      patterns
    end

    def generate_recommendations(patterns, issues)
      recommendations = []

      # Date format matching recommendations
      if patterns[:date_format_issues].any?
        recommendations << {
          category: "date_format_matching",
          priority: "medium",
          issue_count: patterns[:date_format_issues].length,
          description: "Dates are close but not matching exactly - likely format mismatch",
          recommendation: "Ensure M/D/YYYY format (single-digit month/day) is included in date_str_variations in check_date_in_evidence_sources method",
          affected_forms: patterns[:date_format_issues].map { |i| i[:form_reference] }.compact.uniq
        }
      end

      # Trigger detection recommendations
      trigger_issues_by_trigger = patterns[:trigger_detection_issues].group_by { |i| i[:start_trigger] }
      trigger_issues_by_trigger.each do |trigger, trigger_issues|
        recommendations << {
          category: "trigger_detection",
          priority: "high",
          issue_count: trigger_issues.length,
          description: "Missing tasks with trigger: #{trigger}",
          recommendation: "Add anchor pattern for '#{trigger}' in extract_anchor_dates_from_text method",
          affected_forms: trigger_issues.map { |i| i[:form_reference] }.compact.uniq,
          trigger: trigger
        }
      end

      # Form matching recommendations
      if patterns[:form_matching_issues].any?
        form_issues_by_form = patterns[:form_matching_issues].group_by { |i| i[:form_reference] }
        form_issues_by_form.each do |form_ref, form_issues|
          recommendations << {
            category: "form_matching",
            priority: "medium",
            issue_count: form_issues.length,
            description: "Tasks from #{form_ref} not being matched to ground truth",
            recommendation: "Improve form reference matching logic to handle variations like '#{form_ref}'",
            affected_forms: [ form_ref ]
          }
        end
      end

      # Date calculation recommendations
      if patterns[:date_calculation_issues].any?
        recommendations << {
          category: "date_calculation",
          priority: "high",
          issue_count: patterns[:date_calculation_issues].length,
          description: "Large date differences suggest calculation errors",
          recommendation: "Review computation rules (A, B, D) and trigger date resolution for affected tasks",
          affected_forms: patterns[:date_calculation_issues].map { |i| i[:form_reference] }.compact.uniq
        }
      end

      recommendations.sort_by { |r| priority_weight(r[:priority]) }.reverse
    end

    def priority_weight(priority)
      case priority
      when "high"
        3
      when "medium"
        2
      when "low"
        1
      else
        0
      end
    end

    def group_issues_by_category(issues)
      issues.group_by { |i| i[:category] || "unknown" }
    end

    def identify_priority_issues(issues)
      issues
        .select { |i| i[:severity] == "high" }
        .sort_by { |i| i[:date_difference] || 0 }
        .reverse
        .first(10)
    end

    def analyze_date_calculations(validation_results)
      analysis = {
        offset_day_mismatches: [],
        rule_mismatches: [],
        trigger_issues: []
      }

      validation_results.each do |result|
        next unless result[:status] == "mismatch" && result[:date_difference_days]

        # Check if the difference suggests wrong offset days
        if result[:timeframe_days] && result[:date_difference_days] > 0
          # If difference is close to a multiple of timeframe days, might be offset issue
          if (result[:date_difference_days] % result[:timeframe_days] == 0) ||
             (result[:date_difference_days] <= result[:timeframe_days])
            analysis[:offset_day_mismatches] << {
              task: result[:task_name],
              expected_days: result[:timeframe_days],
              actual_difference: result[:date_difference_days],
              suggestion: "Check if offset days extraction is using default instead of contract value"
            }
          end
        end

        # Check trigger issues
        if result[:start_trigger] && result[:start_trigger] != "Mutual Acceptance"
          analysis[:trigger_issues] << {
            task: result[:task_name],
            trigger: result[:start_trigger],
            issue: "Trigger event may not be detected or resolved correctly"
          }
        end
      end

      analysis
    end

    def generate_recommendations(patterns, issues, validation_results)
      recommendations = []

      # Date format matching recommendations
      if patterns[:date_format_issues].any?
        recommendations << {
          category: "date_format_matching",
          priority: "medium",
          issue_count: patterns[:date_format_issues].length,
          description: "Dates are close but not matching exactly - likely format mismatch",
          recommendation: "Ensure M/D/YYYY format (single-digit month/day) is included in date_str_variations in check_date_in_evidence_sources method",
          affected_forms: patterns[:date_format_issues].map { |i| i[:form_reference] }.compact.uniq
        }
      end

      # Trigger detection recommendations
      trigger_issues_by_trigger = patterns[:trigger_detection_issues].group_by { |i| i[:start_trigger] }
      trigger_issues_by_trigger.each do |trigger, trigger_issues|
        recommendations << {
          category: "trigger_detection",
          priority: "high",
          issue_count: trigger_issues.length,
          description: "Missing tasks with trigger: #{trigger}",
          recommendation: "Add anchor pattern for '#{trigger}' in extract_anchor_dates_from_text method",
          affected_forms: trigger_issues.map { |i| i[:form_reference] }.compact.uniq,
          trigger: trigger
        }
      end

      # Form matching recommendations
      if patterns[:form_matching_issues].any?
        form_issues_by_form = patterns[:form_matching_issues].group_by { |i| i[:form_reference] }
        form_issues_by_form.each do |form_ref, form_issues|
          recommendations << {
            category: "form_matching",
            priority: "medium",
            issue_count: form_issues.length,
            description: "Tasks from #{form_ref} not being matched to ground truth",
            recommendation: "Improve form reference matching logic to handle variations like '#{form_ref}'",
            affected_forms: [ form_ref ]
          }
        end
      end

      # Date calculation recommendations
      if patterns[:date_calculation_issues].any?
        date_analysis = analyze_date_calculations(validation_results)

        recommendations << {
          category: "date_calculation",
          priority: "high",
          issue_count: patterns[:date_calculation_issues].length,
          description: "Large date differences suggest calculation errors",
          recommendation: "Review computation rules (A, B, D) and trigger date resolution for affected tasks. Check if default days are being used instead of contract values.",
          affected_forms: patterns[:date_calculation_issues].map { |i| i[:form_reference] }.compact.uniq,
          offset_mismatches: date_analysis[:offset_day_mismatches]
        }
      end

      recommendations.sort_by { |r| priority_weight(r[:priority]) }.reverse
    end

    def empty_analysis
      {
        total_issues: 0,
        issues_by_category: {},
        patterns: {
          date_format_issues: [],
          trigger_detection_issues: [],
          form_matching_issues: [],
          date_calculation_issues: []
        },
        recommendations: [],
        priority_issues: [],
        date_calculation_analysis: {
          offset_day_mismatches: [],
          rule_mismatches: [],
          trigger_issues: []
        }
      }
    end
  end
end
