require "set"

module Tasks
  module Support
    class DateGroundTruthValidator
      require_relative "../../../app/services/date_calculation_service"
      def validate_analysis_against_ground_truth(analysis_result, ground_truth_entries)
        return empty_validation_result if ground_truth_entries.empty?

        validation_results = []
        matched_ground_truth_indices = Set.new

        # Extract all tasks from analysis result
        tasks = extract_tasks_from_analysis(analysis_result)

        # Validate each task
        tasks.each do |task|
          match_result = match_task_to_ground_truth(task, ground_truth_entries, matched_ground_truth_indices, analysis_result)
          validation_results << match_result if match_result
        end

        # Find missing tasks (in CSV but not extracted)
        missing_tasks = find_missing_tasks(ground_truth_entries, matched_ground_truth_indices)
        validation_results.concat(missing_tasks)

        # Calculate metrics
        metrics = calculate_accuracy_metrics(validation_results, ground_truth_entries.length)

        {
          validation_results: validation_results,
          metrics: metrics,
          total_ground_truth_entries: ground_truth_entries.length,
          total_extracted_tasks: tasks.length
        }
      end

      private

      def extract_tasks_from_analysis(analysis_result)
        tasks = []

        forms = analysis_result["forms"] || []
        forms.each do |form|
          form_tasks = form["tasks"] || []
          form_tasks.each do |task|
            # Skip tasks with no deadline_key and no taskName (likely incomplete)
            next if task["deadline_key"].blank? && (task["taskName"].blank? || task["taskName"].nil?)

            tasks << {
              task: task,
              form: form,
              form_number: extract_form_number(form)
            }
          end
        end

        tasks
      end

      def extract_form_number(form)
        form_code = form["form_code"] || form["name"] || ""
        match = form_code.to_s.match(/(\d+[A-Z]*)/i)
        match ? match[1].upcase : nil
      end

      def match_task_to_ground_truth(task_info, ground_truth_entries, matched_indices, analysis_result = nil)
        task = task_info[:task]
        form_number = task_info[:form_number]

        task_name = task["taskName"] || task["task_name"] || ""
        deadline_key = task["deadline_key"] || task["deadlineKey"] || ""
        due_date = extract_due_date(task, analysis_result)

        # Find best matching ground truth entry
        best_match = nil
        best_match_index = nil
        best_score = 0

        ground_truth_entries.each_with_index do |gt_entry, index|
          next if matched_indices.include?(index)

          score = calculate_match_score(task_name, deadline_key, form_number, gt_entry)
          if score > best_score
            best_score = score
            best_match = gt_entry
            best_match_index = index
          end
        end

        # Only consider it a match if score is above threshold
        return nil if best_score < 0.5

        matched_indices.add(best_match_index)

        # Compare dates
        expected_date = best_match[:calculated_deadline]
        date_comparison = compare_dates(due_date, expected_date)

        result = {
          task_name: task_name,
          deadline_key: deadline_key,
          form_reference: best_match[:form_reference],
          form_number: form_number,
          status: date_comparison[:status],
          extracted_date: due_date&.strftime("%m-%d-%Y"),
          expected_date: expected_date&.strftime("%m/%d/%Y"),
          date_difference_days: date_comparison[:difference_days],
          discrepancy_category: date_comparison[:category],
          start_trigger: best_match[:start_trigger],
          timeframe_days: best_match[:timeframe_days],
          notes: best_match[:notes],
          match_score: best_score
        }

        # Add explain mode output for mismatches
        if date_comparison[:status] == "mismatch"
          result[:mismatch_debug] = generate_mismatch_debug(task, due_date, expected_date, best_match, analysis_result)
        end

        result
      end

      def calculate_match_score(task_name, deadline_key, form_number, gt_entry)
        score = 0.0

      # Deadline key matching (60% weight) - increased from 50% for more reliable matching
      if deadline_key.present?
        expected_deadline_keys = map_contingency_to_deadline_key(gt_entry[:contingency], gt_entry[:form_reference])
        if expected_deadline_keys
          # Handle both single string and array of possible keys
          expected_keys = expected_deadline_keys.is_a?(Array) ? expected_deadline_keys : [ expected_deadline_keys ]
          deadline_key_normalized = deadline_key.to_s.downcase.gsub(/[^a-z0-9_]/, "_")

          expected_keys.each do |expected_key|
            expected_normalized = expected_key.to_s.downcase.gsub(/[^a-z0-9_]/, "_")
            # Exact match or contains match (for variations like "_1_a__loan_application" vs "loan_application")
            if deadline_key_normalized == expected_normalized ||
               deadline_key_normalized.include?(expected_normalized) ||
               expected_normalized.include?(deadline_key_normalized)
              score += 0.6
              break
            end
          end
        end
      end

      # Form number + deadline_key combination matching (25% weight) - new, higher priority
      if form_number && deadline_key.present? && gt_entry[:form_reference].present?
        if forms_match?(form_number, gt_entry[:form_reference])
          # Boost score if form matches AND deadline_key matches
          expected_deadline_keys = map_contingency_to_deadline_key(gt_entry[:contingency], gt_entry[:form_reference])
          if expected_deadline_keys
            expected_keys = expected_deadline_keys.is_a?(Array) ? expected_deadline_keys : [ expected_deadline_keys ]
            deadline_key_normalized = deadline_key.to_s.downcase.gsub(/[^a-z0-9_]/, "_")
            if expected_keys.any? { |k| k.to_s.downcase.gsub(/[^a-z0-9_]/, "_") == deadline_key_normalized }
              score += 0.25
            else
              score += 0.15  # Form matches but deadline_key doesn't
            end
          else
            score += 0.15  # Form matches
          end
        end
      elsif form_number && gt_entry[:form_reference].present?
        # Form reference matching (15% weight) - reduced from 30% since we have combination matching above
        if forms_match?(form_number, gt_entry[:form_reference])
          score += 0.15
        end
      end

        # Task name matching (15% weight) - reduced from 20%
        # If task_name is null/empty but we have deadline_key match, still give some score
        if task_name.present? && gt_entry[:contingency].present?
          name_similarity = calculate_name_similarity(task_name, gt_entry[:contingency])
          score += name_similarity * 0.2
        elsif task_name.blank? && deadline_key.present?
          # Task has no name but has deadline_key - if deadline_key matched, give partial score
          # This handles cases like loan_application tasks that might not have taskName
          score += 0.1 if score >= 0.3  # Only if we already have form match
        end

        score
      end

      def map_contingency_to_deadline_key(contingency, form_reference)
        contingency_lower = contingency.to_s.downcase
        form_ref_lower = form_reference.to_s.downcase

        # Map common CSV contingency names to deadline_keys
        case
        when contingency_lower.include?("earnest money") && contingency_lower.include?("deposit")
          "earnest_money_delivery"
        when contingency_lower.include?("information verification")
          "information_verification"
        when contingency_lower.include?("financing contingency") && form_ref_lower.include?("22a")
          # Match various loan_application deadline_key variations
          [ "loan_application", "_1_a__loan_application", "form22a_p1a_loan_application" ]
        when contingency_lower.include?("notice to perform") && form_ref_lower.include?("22a")
          "seller_notice_to_perform"
        when contingency_lower.include?("attorney review") && form_ref_lower.include?("22ra")
          "attorney_review"
        when contingency_lower.include?("title review") && form_ref_lower.include?("22t")
          # Match title review variations
          [ "title_review", "title_buyer_review", "form22t_p1_title_review" ]
        when contingency_lower.include?("inspection period") && form_ref_lower.include?("35")
        "initial_inspection_period"
        when (contingency_lower.include?("inspection response") || contingency_lower.include?("inspection response- child") || contingency_lower.include?("inspection response (child)")) && (form_ref_lower.include?("35r") || form_ref_lower.include?("35"))
        "inspection_response"
        when contingency_lower.include?("evidence of funds") && form_ref_lower.include?("22ef")
        "evidence_of_funds"
        when (contingency_lower.include?("homeowners association") || contingency_lower.include?("hoa")) && form_ref_lower.include?("22d") && !contingency_lower.include?("disapproval")
        "hoa_buyer_review"
        when (contingency_lower.include?("buyer disapproval") || contingency_lower.include?("buyer to give disapproval") || contingency_lower.include?("disapproval")) && form_ref_lower.include?("22d")
        "hoa_buyer_disapproval"
        when (contingency_lower.include?("homeowners insurance") || contingency_lower.include?("homeowners insurance application")) && form_ref_lower.include?("22vv") && !contingency_lower.include?("approval")
        [ "insurance_application", "insurance_waiver" ]
        when contingency_lower.include?("insurance approval") && form_ref_lower.include?("22vv")
        "insurance_approval"
        when contingency_lower.include?("closing date")
        "closing_date"
        else
        nil
        end
    end

      def extract_form_from_reference(form_reference)
        # Handle variations like "Form 21", "Form 21 Earnest Money", "Form 22A 1", "Form 22A 2. A"
        # Extract base form number (e.g., "21", "22A", "35")
        match = form_reference.to_s.match(/(\d+[A-Z]*)/i)
        match ? match[1].upcase : nil
      end

      def forms_match?(extracted_form, csv_form_reference)
        return false unless extracted_form && csv_form_reference.present?

        csv_base_form = extract_form_from_reference(csv_form_reference)
        return false unless csv_base_form

        # Match base forms (e.g., "21" matches "Form 21" or "Form 21 Earnest Money")
        extracted_form.match?(/^#{csv_base_form}/i) || csv_base_form.match?(/^#{extracted_form}/i)
      end

      def calculate_name_similarity(name1, name2)
        return 0.0 if name1.nil? || name2.nil?

        n1 = normalize_task_name(name1)
        n2 = normalize_task_name(name2)

        # Exact match
        return 1.0 if n1 == n2

        # One contains the other
        return 0.8 if n1.include?(n2) || n2.include?(n1)

        # Word overlap
        words1 = n1.split(/\s+/).reject { |w| w.length < 3 }
        words2 = n2.split(/\s+/).reject { |w| w.length < 3 }

        return 0.0 if words1.empty? || words2.empty?

        common_words = words1 & words2
        overlap_ratio = common_words.length.to_f / [ words1.length, words2.length ].max

        overlap_ratio
      end

      def normalize_task_name(name)
        name
          .downcase
          .gsub(/[^a-z0-9\s]/, " ")
          .gsub(/\s+/, " ")
          .strip
          .gsub(/\b(child|parent)\b/i, "")
          .gsub(/\b(specific\s+)?term\s+\d+\b/i, "")  # Remove "Specific Term 7", "Term 7", etc.
          .gsub(/\bparagraph\s+\d+\b/i, "")  # Remove "Paragraph 2"
          .gsub(/\b¶\s*\d+\b/i, "")  # Remove "¶2"
          .strip
      end

      def extract_due_date(task, analysis_result = nil)
        due_date = task["dueDate"] || task["due_date"]

        # If task has closing_date deadline_key but no resolved date, check top-level closeDate
        if task["deadline_key"] == "closing_date" &&
           (due_date.nil? || (due_date.is_a?(Hash) && due_date["normalized"].nil?)) &&
           analysis_result
          close_date = analysis_result["closeDate"]
          if close_date
            # Parse the closeDate (could be string or hash)
            parsed_date = if close_date.is_a?(Hash)
              DateCalculationService.parse_date(close_date["normalized"] || close_date["value"])
            else
              DateCalculationService.parse_date(close_date)
            end
            return parsed_date if parsed_date
          end
        end

        # Normal extraction

        return nil unless due_date

        # Handle hash format with normalized date
        if due_date.is_a?(Hash)
          normalized = due_date["normalized"] || due_date[:normalized]
          return DateCalculationService.parse_date(normalized) if normalized
        end

        # Handle string format
        if due_date.is_a?(String)
          return DateCalculationService.parse_date(due_date)
        end

        nil
      end

      def compare_dates(extracted_date, expected_date, tolerance_days: 0)
        return { status: "missing", category: "missing_date", difference_days: nil } if extracted_date.nil? && expected_date.nil?
        return { status: "missing", category: "missing_extracted_date", difference_days: nil } if extracted_date.nil?
        return { status: "missing", category: "missing_expected_date", difference_days: nil } if expected_date.nil?

        difference_days = (extracted_date - expected_date).abs.to_i

        if difference_days <= tolerance_days
          { status: "match", category: "exact_match", difference_days: difference_days }
        else
          category = difference_days == 1 ? "off_by_1_day" : "off_by_days"
          { status: "mismatch", category: category, difference_days: difference_days }
        end
      end

      def find_missing_tasks(ground_truth_entries, matched_indices)
        missing = []

        ground_truth_entries.each_with_index do |gt_entry, index|
          next if matched_indices.include?(index)

          missing << {
            task_name: gt_entry[:contingency],
            form_reference: gt_entry[:form_reference],
            status: "missing",
            expected_date: gt_entry[:calculated_deadline]&.strftime("%m/%d/%Y"),
            start_trigger: gt_entry[:start_trigger],
            timeframe_days: gt_entry[:timeframe_days],
            notes: gt_entry[:notes],
            discrepancy_category: "missing_task"
          }
        end

        missing
      end

      def calculate_accuracy_metrics(validation_results, total_ground_truth)
        return empty_metrics if validation_results.empty?

        matches = validation_results.count { |r| r[:status] == "match" }
        mismatches = validation_results.count { |r| r[:status] == "mismatch" }
        missing = validation_results.count { |r| r[:status] == "missing" && r[:discrepancy_category] == "missing_task" }

        total_validated = matches + mismatches
        accuracy_rate = total_validated > 0 ? (matches.to_f / total_validated * 100).round(1) : 0.0

        # Calculate average date difference for mismatches
        mismatch_diffs = validation_results
          .select { |r| r[:status] == "mismatch" && r[:date_difference_days] }
          .map { |r| r[:date_difference_days] }

        avg_date_difference = mismatch_diffs.any? ? (mismatch_diffs.sum.to_f / mismatch_diffs.length).round(1) : 0.0

        {
          accuracy_rate: accuracy_rate,
          matches_count: matches,
          mismatches_count: mismatches,
          missing_tasks_count: missing,
          total_validated: total_validated,
          average_date_difference_days: avg_date_difference
        }
      end

      def empty_validation_result
        {
          validation_results: [],
          metrics: empty_metrics,
          total_ground_truth_entries: 0,
          total_extracted_tasks: 0
        }
      end

    def empty_metrics
      {
        accuracy_rate: 0.0,
        matches_count: 0,
        mismatches_count: 0,
        missing_tasks_count: 0,
        total_validated: 0,
        average_date_difference_days: 0.0
      }
    end

    def generate_mismatch_debug(task, extracted_date, expected_date, ground_truth_entry, analysis_result)
      # Extract computation path from task
      computed_path = {
        trigger_used: nil,
        trigger_date: nil,
        trigger_evidence: nil,
        rule_used: nil,
        days_used: nil,
        day_type: nil,
        anchor: nil,
        inclusive: nil,
        computed_date: extracted_date&.strftime("%m-%d-%Y")
      }

      # Try to find trigger information from task
      trigger_event = task["trigger_event"] || task["triggerEvent"]
      trigger_date = task["trigger_date"] || task["triggerDate"]
      trigger_evidence = task["trigger_evidence"] || task["triggerEvidence"]

      if trigger_event
        computed_path[:trigger_used] = trigger_event
      end

      if trigger_date
        # Parse trigger date if it's a string
        trigger_date_parsed = trigger_date.is_a?(Date) ? trigger_date : DateCalculationService.parse_date(trigger_date)
        computed_path[:trigger_date] = trigger_date_parsed&.strftime("%m-%d-%Y")
      end

      if trigger_evidence
        # Extract evidence snippet (first 200 chars)
        evidence_text = if trigger_evidence.is_a?(Hash)
          trigger_evidence[:snippet] || trigger_evidence["snippet"] || trigger_evidence[:text] || trigger_evidence["text"] || trigger_evidence.to_s
        else
          trigger_evidence.to_s
        end
        computed_path[:trigger_evidence] = evidence_text.to_s[0, 200]
      end

      # Try to find constraint or rule information
      if task["constraint"]
        constraint = task["constraint"]
        offset_days = constraint[:offset_days] || constraint["offset_days"]
        day_type = constraint[:day_type] || constraint["day_type"] || "calendar"
        anchor = constraint[:anchor] || constraint["anchor"]
        inclusive = constraint[:inclusive] || constraint["inclusive"] || false

        computed_path[:days_used] = offset_days
        computed_path[:day_type] = day_type
        computed_path[:anchor] = anchor
        computed_path[:inclusive] = inclusive

        rule_desc = "+#{offset_days} #{day_type} days"
        rule_desc += ", #{anchor}" if anchor
        rule_desc += inclusive ? ", inclusive" : ", exclusive"
        computed_path[:rule_used] = rule_desc
      elsif task["offset_rule"] || task["offsetRule"]
        rule = task["offset_rule"] || task["offsetRule"]
        days = task["offset_days"] || task["offsetDays"] || ground_truth_entry[:timeframe_days]
        day_type = task["day_type"] || task["dayType"] || "calendar"
        computed_path[:days_used] = days
        computed_path[:day_type] = day_type
        computed_path[:rule_used] = "Rule #{rule}, #{days} #{day_type} days"
      end

      # Expected path hint
      expected_path_hint = {
        trigger_expected: ground_truth_entry[:start_trigger] || "mutual_acceptance",
        days_expected: ground_truth_entry[:timeframe_days],
        expected_date: expected_date&.strftime("%m/%d/%Y")
      }

      if ground_truth_entry[:timeframe_days]
        expected_path_hint[:rule_expected] = "+#{ground_truth_entry[:timeframe_days]} days (from CSV)"
      end

      # Find candidate alternatives from other tasks with same deadline_key
      candidates = []
      if analysis_result && task["deadline_key"]
        deadline_key = task["deadline_key"] || task["deadlineKey"]
        forms = analysis_result["forms"] || []
        forms.each do |form|
          form_tasks = form["tasks"] || []
          form_tasks.each do |other_task|
            next if other_task == task
            other_key = other_task["deadline_key"] || other_task["deadlineKey"]
            if other_key == deadline_key && other_task["dueDate"] && other_task["dueDate"]["normalized"]
              candidates << {
                task_name: other_task["taskName"] || other_task["task_name"],
                date: other_task["dueDate"]["normalized"],
                trigger: other_task["trigger_event"] || other_task["triggerEvent"],
                rule: other_task["offset_rule"] || other_task["offsetRule"]
              }
            end
          end
        end
      end

      {
        computed_path: computed_path,
        expected_path_hint: expected_path_hint,
        candidates: candidates
      }
    end
    end
  end
end
