require "date"
require "set"

module Ai
  class ContingencyTimelineEngine
    TRIGGER_STATUSES = {
      unknown: "unknown",
      waiting_for_evidence: "waiting_for_evidence",
      ready: "ready"
    }.freeze

    attr_reader :rules, :ui_tree, :trigger_dag, :activation_states
    attr_accessor :extracted_facts

    def initialize
      @rules = load_hierarchy_v2
      @ui_tree = build_ui_tree
      @trigger_dag = build_trigger_dag
      @activation_states = {}
      @extracted_facts = []
      initialize_activation_states
    end

    def load_hierarchy_v2
      timeline_path = Rails.root.join("config", "contingency_timeline_hierarchy_v2.yml")
      if File.exist?(timeline_path)
        data = YAML.load_file(timeline_path)
        data["contingency_timeline"] || []
      else
        Rails.logger.warn("Contingency timeline hierarchy v2 file not found at #{timeline_path}")
        []
      end
    end

    def build_ui_tree
      tree = {}
      @rules.each do |rule|
        group_id = rule["ui_group_id"]
        next unless group_id

        tree[group_id] ||= {
          group_id: group_id,
          form: rule["form"],
          rules: []
        }

        tree[group_id][:rules] << {
          wbs: rule["wbs"],
          ui_parent_wbs: rule["ui_parent_wbs"],
          ui_level: rule["ui_level"],
          hierarchy_level: rule["hierarchy_level"],
          rule: rule
        }
      end

      tree.each_value do |group|
        group[:rules].sort_by! { |r| r[:wbs] }
      end

      tree
    end

    def build_trigger_dag
      dag = {}
      @rules.each do |rule|
        wbs = rule["wbs"]
        depends_on = rule["depends_on_wbs"]
        trigger_type = rule.dig("trigger_meta", "type")

        dag[wbs] = {
          rule: rule,
          depends_on_wbs: depends_on,
          trigger_type: trigger_type,
          children: []
        }
      end

      dag.each do |wbs, node|
        parent_wbs = node[:depends_on_wbs]
        if parent_wbs && dag[parent_wbs]
          dag[parent_wbs][:children] << wbs
        end
      end

      dag
    end

    def initialize_activation_states
      @rules.each do |rule|
        wbs = rule["wbs"]
        @activation_states[wbs] = {
          is_applicable: false,
          trigger_status: TRIGGER_STATUSES[:unknown],
          trigger_date: nil,
          deadline_date: nil,
          trigger_evidence: nil,
          deadline_computation: nil
        }
      end
    end

    def applicable_forms(forms_detected)
      form_names = forms_detected.map { |f| f[:form_number] || f["form_number"] || f[:form_name] || f["form_name"] }.compact

      @rules.each do |rule|
        form_name = rule["form"]
        wbs = rule["wbs"]

        is_applicable = form_names.any? do |detected|
          form_name.include?(detected.to_s) || detected.to_s.include?(form_name.gsub(/[^A-Z0-9]/, ""))
        end

        @activation_states[wbs][:is_applicable] = is_applicable
      end
    end

    def resolve_triggers_with_facts(trigger_facts, evidence_index: nil)
      # Use typed trigger facts instead of generic anchor facts
      trigger_facts_by_type = trigger_facts.group_by(&:type)

      Rails.logger.info("TimelineEngine: Resolving triggers with #{trigger_facts.length} trigger facts")
      Rails.logger.info("TimelineEngine: Trigger facts by type: #{trigger_facts_by_type.keys.map(&:to_s).join(', ')}")
      trigger_facts_by_type.each do |type, facts|
        Rails.logger.info("TimelineEngine:   #{type}: #{facts.map { |f| f.date&.strftime("%m-%d-%Y") }.join(', ')}")
      end

      topological_order.each do |wbs|
        next unless @activation_states[wbs][:is_applicable]

        node = @trigger_dag[wbs]
        next unless node

        rule = node[:rule]
        trigger_meta = rule["trigger_meta"] || {}
        trigger_type = trigger_meta["type"]
        section = rule["section"] || rule["rule_id"] || wbs

        if node[:depends_on_wbs]
          dependency_wbs = node[:depends_on_wbs]
          dependency_state = @activation_states[dependency_wbs]

          unless dependency_state[:trigger_status] == TRIGGER_STATUSES[:ready]
            @activation_states[wbs][:trigger_status] = TRIGGER_STATUSES[:waiting_for_evidence]
            Rails.logger.debug("TimelineEngine: WBS #{wbs} (#{section}) waiting for dependency #{dependency_wbs}")
            next
          end
        end

        case trigger_type
        when "computed"
          resolve_computed_trigger_with_facts(wbs, rule, trigger_facts_by_type)
        when "evidence"
          resolve_evidence_trigger(wbs, rule, evidence_index)
        when "user_action"
          resolve_user_action_trigger(wbs, rule, evidence_index)
        else
          @activation_states[wbs][:trigger_status] = TRIGGER_STATUSES[:unknown]
          Rails.logger.debug("TimelineEngine: WBS #{wbs} (#{section}) unknown trigger type: #{trigger_type}")
        end
      end
    end

    def resolve_triggers(anchor_facts, evidence_index: nil)
      anchor_dates = extract_anchor_dates(anchor_facts)

      topological_order.each do |wbs|
        next unless @activation_states[wbs][:is_applicable]

        node = @trigger_dag[wbs]
        next unless node

        rule = node[:rule]
        trigger_meta = rule["trigger_meta"] || {}
        trigger_type = trigger_meta["type"]

        if node[:depends_on_wbs]
          dependency_wbs = node[:depends_on_wbs]
          dependency_state = @activation_states[dependency_wbs]

          unless dependency_state[:trigger_status] == TRIGGER_STATUSES[:ready]
            @activation_states[wbs][:trigger_status] = TRIGGER_STATUSES[:waiting_for_evidence]
            next
          end
        end

        case trigger_type
        when "computed"
          resolve_computed_trigger(wbs, rule, anchor_dates)
        when "evidence"
          resolve_evidence_trigger(wbs, rule, evidence_index)
        when "user_action"
          resolve_user_action_trigger(wbs, rule, evidence_index)
        else
          @activation_states[wbs][:trigger_status] = TRIGGER_STATUSES[:unknown]
        end
      end
    end

    def compute_deadlines(timezone: "America/Los_Angeles")
      @rules.each do |rule|
        wbs = rule["wbs"]
        state = @activation_states[wbs]

        next unless state[:is_applicable]
        next unless state[:trigger_status] == TRIGGER_STATUSES[:ready]
        next unless state[:trigger_date]

        # Check for structured constraint first, then extracted fact value, then defaults
        constraint = find_constraint_for_rule(rule)
        if constraint
          # Use structured constraint for computation
          deadline_date = compute_deadline_from_constraint(state[:trigger_date], constraint, timezone)
          state[:deadline_date] = deadline_date
          state[:deadline_computation] = {
            constraint: constraint,
            trigger_date: state[:trigger_date]
          }
          Rails.logger.info("TimelineEngine: Using structured constraint for rule #{rule['rule_id']}: #{constraint.inspect}")
        else
          # Fallback to extracted days or defaults
          extracted_days = find_extracted_days_for_rule(rule)
          days = extracted_days || rule["fixed_days"] || rule["default_days"]
          if extracted_days
            Rails.logger.info("TimelineEngine: Using extracted days #{extracted_days} for rule #{rule['rule_id']} (default was #{rule['default_days']})")
          end
          next unless days

          computation_rule = rule["computation_rule"] || "A"
          trigger_date = state[:trigger_date]

          deadline_date = compute_deadline_date(trigger_date, days, computation_rule, timezone)

          state[:deadline_date] = deadline_date
          state[:deadline_computation] = {
            rule: computation_rule,
            days: days,
            trigger_date: trigger_date
          }

          Rails.logger.info("TimelineEngine: Computed deadline for WBS #{wbs} (#{rule['section'] || rule['event']}): #{deadline_date.strftime("%m-%d-%Y")} from trigger #{trigger_date.strftime("%m-%d-%Y")} + #{days} days (Rule #{computation_rule})")
        end
      end
    end

    def find_extracted_days_for_rule(rule)
      return nil if @extracted_facts.empty?

      rule_id = rule["rule_id"]
      section = rule["section"] || ""
      event = rule["event"] || ""
      form = rule["form"] || ""

      # Infer deadline_key from rule
      deadline_key = infer_deadline_key_from_rule(rule)
      form_number = extract_form_number_from_rule(form)

      Rails.logger.debug("TimelineEngine: Looking for extracted days for rule #{rule_id}, deadline_key: #{deadline_key}, form: #{form_number}")
      Rails.logger.debug("TimelineEngine: Available facts: #{@extracted_facts.map { |f| "#{f[:field_key] || f['field_key']}=#{f[:value] || f['value']}" }.join(', ')}")

      # Try to match by field_key (most reliable) - facts use :field_key (symbol) or "field_key" (string)
      if deadline_key
        matching_fact = @extracted_facts.find do |fact|
          fact_key = (fact[:field_key] || fact["field_key"])&.to_s&.downcase&.gsub(/[^a-z0-9_]/, "_")
          expected_key = deadline_key.to_s.downcase.gsub(/[^a-z0-9_]/, "_")
          matches = fact_key == expected_key
          Rails.logger.debug("TimelineEngine: Comparing fact_key '#{fact_key}' with expected_key '#{expected_key}': #{matches}")
          matches
        end
        if matching_fact
          fact_value = matching_fact[:value] || matching_fact["value"]
          # Handle both Integer and String values
          if fact_value && (fact_value.is_a?(Integer) || (fact_value.is_a?(String) && fact_value.match?(/^\d+$/)))
            days = fact_value.to_i
            Rails.logger.info("TimelineEngine: Using extracted value #{days} for #{deadline_key} (rule: #{rule_id})")
            return days
          else
            Rails.logger.debug("TimelineEngine: Fact found but value is not an integer: #{fact_value.inspect} (#{fact_value.class})")
          end
        end
      end

      # Try to match by form number and field_key
      if form_number && deadline_key
        matching_fact = @extracted_facts.find do |fact|
          fact_form = (fact[:form_number] || fact["form_number"])&.to_s
          fact_key = (fact[:field_key] || fact["field_key"])&.to_s&.downcase&.gsub(/[^a-z0-9_]/, "_")
          expected_key = deadline_key.to_s.downcase.gsub(/[^a-z0-9_]/, "_")
          fact_form == form_number.to_s && fact_key == expected_key
        end
        if matching_fact
          fact_value = matching_fact[:value] || matching_fact["value"]
          if fact_value && (fact_value.is_a?(Integer) || (fact_value.is_a?(String) && fact_value.match?(/^\d+$/)))
            days = fact_value.to_i
            Rails.logger.info("TimelineEngine: Using extracted value #{days} for #{deadline_key} in Form #{form_number}")
            return days
          end
        end
      end

      # Try to match by section/event keywords as fallback
      section_keywords = extract_keywords(section)
      event_keywords = extract_keywords(event)

      matching_fact = @extracted_facts.find do |fact|
        fact_label = (fact[:field_label] || fact["field_label"] || "").downcase
        fact_key = (fact[:field_key] || fact["field_key"] || "").to_s.downcase
        fact_value = fact[:value] || fact["value"]

        # Check if fact matches section or event keywords
        (section_keywords.any? { |kw| fact_label.include?(kw) || fact_key.include?(kw) } ||
         event_keywords.any? { |kw| fact_label.include?(kw) || fact_key.include?(kw) }) &&
        fact_value && (fact_value.is_a?(Integer) || (fact_value.is_a?(String) && fact_value.match?(/^\d+$/)))
      end

      if matching_fact
        fact_value = matching_fact[:value] || matching_fact["value"]
        days = fact_value.to_i
        Rails.logger.info("TimelineEngine: Using extracted value #{days} matched by keywords")
        return days
      end

      nil
    end

    def find_constraint_for_rule(rule)
      return nil if @extracted_facts.empty?

      deadline_key = infer_deadline_key_from_rule(rule)
      form_number = extract_form_number_from_rule(rule["form"] || "")

      # Find fact with matching deadline_key and constraint
      matching_fact = @extracted_facts.find do |fact|
        fact_key = (fact[:field_key] || fact["field_key"])&.to_s&.downcase&.gsub(/[^a-z0-9_]/, "_")
        fact_form = (fact[:form_number] || fact["form_number"])&.to_s
        expected_key = deadline_key.to_s.downcase.gsub(/[^a-z0-9_]/, "_")
        fact_key == expected_key && (form_number.nil? || fact_form == form_number.to_s)
      end

      matching_fact&.dig(:constraint) || matching_fact&.dig("constraint")
    end

    def compute_deadline_from_constraint(trigger_date, constraint, timezone)
      return nil unless trigger_date && constraint

      base_date = trigger_date.is_a?(Date) ? trigger_date : DateCalculationService.parse_date(trigger_date)
      return nil unless base_date

      offset_days = constraint[:offset_days] || constraint["offset_days"]
      day_type = constraint[:day_type] || constraint["day_type"] || "calendar"
      anchor = constraint[:anchor] || constraint["anchor"] || "day_after_trigger"
      inclusive = constraint[:inclusive] || constraint["inclusive"] || false

      calendar = BusinessDayCalendar.for(:wa_nwmls)

      case anchor
      when "day_after_trigger"
        start_date = base_date + 1
      when "day_of_trigger"
        start_date = base_date
      when "end_of_day"
        start_date = base_date
      else
        start_date = base_date + 1
      end

      if day_type == "business"
        if inclusive && anchor == "day_of_trigger"
          result = calendar.add_business_days_including(base_date, offset_days)
        else
          result = calendar.add_business_days_after(base_date, offset_days)
        end
      else
        # Calendar days
        if inclusive && anchor == "day_of_trigger"
          result = base_date + (offset_days - 1)
        else
          result = base_date + offset_days
        end
        # Adjust to business day if needed
        result = calendar.adjust_to_business_day(result, direction: :forward)
      end

      result
    end

    def extract_form_number_from_rule(form_text)
      return nil unless form_text
      match = form_text.match(/(\d+[A-Z]*)/i)
      match ? match[1] : nil
    end

    def extract_keywords(text)
      return [] unless text
      text.downcase
          .gsub(/[^a-z0-9\s]/, " ")
          .split(/\s+/)
          .reject { |w| w.length < 3 }
          .reject { |w| %w[the and or but for with from].include?(w) }
    end

    def infer_deadline_key_from_rule(rule)
      section = (rule["section"] || "").downcase
      event = (rule["event"] || "").downcase
      form = (rule["form"] || "").downcase

      case
      when section.include?("earnest money") || event.include?("earnest money")
        "earnest_money_delivery"
      when section.include?("information verification") || event.include?("information verification")
        "information_verification"
      when section.include?("loan application") || event.include?("loan application")
        "loan_application"
      when section.include?("notice to perform") || event.include?("notice to perform")
        "seller_notice_to_perform"
      when section.include?("title") && (event.include?("review") || event.include?("buyer"))
        "title_buyer_review"
      when section.include?("inspection") && event.include?("initial")
        "initial_inspection_period"
      when (section.include?("inspection") || form.include?("35r")) && (event.include?("response") || event.include?("reply"))
        "inspection_response"
      when section.include?("evidence of funds") || event.include?("evidence of funds") || form.include?("22ef")
        "evidence_of_funds"
      when (section.include?("hoa") || section.include?("homeowners association")) && (event.include?("delivery") || event.include?("review"))
        "hoa_buyer_review"
      when (section.include?("insurance") || form.include?("22vv")) && (event.include?("application") || event.include?("apply"))
        "insurance_application"
      when (section.include?("insurance") || form.include?("22vv")) && (event.include?("waiver") || event.include?("approval"))
        "insurance_waiver"
      when section.include?("closing") || event.include?("closing")
        "closing_date"
      else
        nil
      end
    end

    def should_create_task?(wbs)
      state = @activation_states[wbs]
      return false unless state[:is_applicable]

      rule = @trigger_dag[wbs]&.dig(:rule)
      return false unless rule

      task_policy = rule["task_policy"] || {}
      create_when = task_policy["create_task_when"] || "always"

      case create_when
      when "always"
        state[:trigger_status] == TRIGGER_STATUSES[:ready] && state[:deadline_date].present?
      when "only_if_evidenced"
        state[:trigger_status] == TRIGGER_STATUSES[:ready] &&
        state[:deadline_date].present? &&
        state[:trigger_evidence].present?
      else
        false
      end
    end

    def create_waiting_task?(wbs)
      state = @activation_states[wbs]
      return false unless state[:is_applicable]

      rule = @trigger_dag[wbs]&.dig(:rule)
      return false unless rule

      task_policy = rule["task_policy"] || {}
      create_when = task_policy["create_task_when"] || "always"

      return false if create_when == "always"

      state[:trigger_status] == TRIGGER_STATUSES[:waiting_for_evidence]
    end

    def get_tasks_for_ui_group(ui_group_id)
      group = @ui_tree[ui_group_id]
      return [] unless group

      tasks = []
      group[:rules].each do |rule_node|
        wbs = rule_node[:wbs]
        rule = rule_node[:rule]
        state = @activation_states[wbs]

        next unless state[:is_applicable]

        if should_create_task?(wbs)
          deadline_key = infer_deadline_key_from_rule(rule)
          task_name = (rule["section"] || rule["event"] || "").to_s
          task_name = task_name.gsub(/\b(buyer|seller)\s+s\b/i, "\\1's")
          tasks << {
            wbs: wbs,
            deadline_key: deadline_key,
            task_name: task_name,
            task_description: rule["event"],
            due_date: state[:deadline_date],
            trigger_date: state[:trigger_date],
            trigger_evidence: state[:trigger_evidence],
            deadline_computation: state[:deadline_computation],
            owner_hint: rule.dig("task_policy", "owner_hint") || "unknown",
            priority: rule.dig("task_policy", "priority") || "normal",
            rule_id: rule["rule_id"],
            ui_level: rule_node[:ui_level],
            hierarchy_level: rule_node[:hierarchy_level],
            is_detected: true
          }
        elsif create_waiting_task?(wbs)
          deadline_key = infer_deadline_key_from_rule(rule)
          tasks << {
            wbs: wbs,
            deadline_key: deadline_key,
            task_name: "Waiting for: #{rule['event']}",
            task_description: "Waiting for trigger evidence: #{rule.dig('trigger_meta', 'source_text')}",
            due_date: nil,
            trigger_date: nil,
            trigger_evidence: nil,
            owner_hint: rule.dig("task_policy", "owner_hint") || "unknown",
            priority: rule.dig("task_policy", "priority") || "normal",
            rule_id: rule["rule_id"],
            ui_level: rule_node[:ui_level],
            hierarchy_level: rule_node[:hierarchy_level],
            waiting_for_trigger: true,
            is_detected: true
          }
        end
      end

      tasks
    end

    def get_all_tasks_by_form
      tasks_by_form = {}

      @ui_tree.each do |ui_group_id, group|
        form_name = group[:form]
        form_number = extract_form_number(form_name)

        tasks = get_tasks_for_ui_group(ui_group_id)
        next if tasks.empty?

        tasks_by_form[form_number] ||= []
        tasks_by_form[form_number].concat(tasks)
      end

      tasks_by_form
    end

    def extract_form_number(form_name)
      match = form_name.to_s.match(/(\d+[A-Z]*)/i)
      match ? match[1].upcase : form_name.to_s.gsub(/[^A-Z0-9]/, "").upcase
    end

    def infer_deadline_key_from_rule(rule)
      section = (rule["section"] || "").downcase
      event = (rule["event"] || "").downcase

      case
      when section.include?("firpta") && !section.include?("right to terminate")
        "firpta_certification"
      when section.include?("firpta") && section.include?("right to terminate")
        "firpta_right_to_terminate"
      when section.include?("appraisal") && event.include?("low")
        "appraisal_low_notice"
      when section.include?("appraisal") && event.include?("response")
        "seller_response_to_appraisal"
      when section.include?("inspection") && event.include?("initial")
        "initial_inspection_period"
      when section.include?("inspection") && event.include?("response")
        "seller_response_to_repairs"
      when section.include?("earnest money")
        "earnest_money_delivery"
      when section.include?("information verification")
        "information_verification"
      else
        section.gsub(/[^a-z0-9]/, "_").gsub(/_+/, "_")
      end
    end

    private

    def extract_anchor_dates(anchor_facts)
      dates = {}

      anchor_facts.each do |fact|
        field_key = fact[:field_key] || fact["field_key"]
        value = fact[:value] || fact["value"]

        parsed_date = parse_date(value)
        next unless parsed_date

        case field_key.to_s
        when "mutual_acceptance_date", "pend_date"
          dates["mutual_acceptance"] = parsed_date
        when "closing_date", "close_date"
          dates["closing_date"] = parsed_date
        end
      end

      Rails.logger.debug("Timeline engine extracted anchor dates: #{dates.inspect}")
      dates
    end

    def resolve_computed_trigger_with_facts(wbs, rule, trigger_facts_by_type)
      trigger_meta = rule["trigger_meta"] || {}
      source_text = trigger_meta["source_text"] || ""
      section = rule["section"] || rule["rule_id"] || wbs

      Rails.logger.info("TimelineEngine: Resolving computed trigger for WBS #{wbs} (#{section}), source_text: '#{source_text}'")

      # Try exact matches first
      trigger_fact = case source_text.downcase
      when /mutual acceptance/
        trigger_facts_by_type[:mutual_acceptance]&.first
      when /closing/, /close/
        trigger_facts_by_type[:closing]&.first
      when /receipt/
        trigger_facts_by_type[:receipt]&.first
      when /effective date/
        trigger_facts_by_type[:effective_date]&.first
      else
        # Try to match more flexibly - check if any trigger fact matches the source text
        matched = trigger_facts_by_type.values.flatten.find do |tf|
          source_text.downcase.include?(tf.type.to_s.gsub("_", " ")) ||
          tf.type.to_s.gsub("_", " ").include?(source_text.downcase)
        end
        matched || trigger_facts_by_type[:mutual_acceptance]&.first  # Default to mutual acceptance
      end

      if trigger_fact && trigger_fact.valid?
        @activation_states[wbs][:trigger_status] = TRIGGER_STATUSES[:ready]
        @activation_states[wbs][:trigger_date] = trigger_fact.date
        @activation_states[wbs][:trigger_evidence] = {
          type: trigger_fact.type,
          date: trigger_fact.date.strftime("%m-%d-%Y"),
          confidence: trigger_fact.confidence,
          evidence: trigger_fact.evidence
        }
        Rails.logger.info("TimelineEngine: ✓ WBS #{wbs} (#{section}) trigger resolved to #{trigger_fact.date.strftime("%m-%d-%Y")} from #{trigger_fact.type} trigger fact")
      else
        # Fallback: try to use mutual acceptance if available (most common trigger)
        fallback_fact = trigger_facts_by_type[:mutual_acceptance]&.first
        if fallback_fact && fallback_fact.valid? && source_text.downcase.include?("mutual")
          @activation_states[wbs][:trigger_status] = TRIGGER_STATUSES[:ready]
          @activation_states[wbs][:trigger_date] = fallback_fact.date
          @activation_states[wbs][:trigger_evidence] = {
            type: fallback_fact.type,
            date: fallback_fact.date.strftime("%m-%d-%Y"),
            confidence: fallback_fact.confidence,
            evidence: fallback_fact.evidence
          }
          Rails.logger.info("TimelineEngine: ✓ WBS #{wbs} (#{section}) trigger resolved via fallback to #{fallback_fact.date.strftime("%m-%d-%Y")} from mutual_acceptance")
        else
          @activation_states[wbs][:trigger_status] = TRIGGER_STATUSES[:waiting_for_evidence]
          if trigger_fact
            Rails.logger.warn("TimelineEngine: ✗ WBS #{wbs} (#{section}) trigger fact found but invalid: #{trigger_fact.inspect}")
          else
            Rails.logger.warn("TimelineEngine: ✗ WBS #{wbs} (#{section}) trigger unresolved - no matching trigger fact found for source_text: '#{source_text}'")
            Rails.logger.warn("TimelineEngine:   Available trigger fact types: #{trigger_facts_by_type.keys.map(&:to_s).join(', ')}")
          end
        end
      end
    end

    def resolve_computed_trigger(wbs, rule, anchor_dates)
      trigger_meta = rule["trigger_meta"] || {}
      source_text = trigger_meta["source_text"] || ""

      trigger_date = case source_text.downcase
      when /mutual acceptance/
        anchor_dates["mutual_acceptance"]
      when /closing/, /close/
        anchor_dates["closing_date"]
      else
        anchor_dates["mutual_acceptance"]
      end

      if trigger_date
        @activation_states[wbs][:trigger_status] = TRIGGER_STATUSES[:ready]
        @activation_states[wbs][:trigger_date] = trigger_date
        Rails.logger.debug("Timeline engine: WBS #{wbs} (#{rule['section']}) trigger resolved to #{trigger_date}")
      else
        @activation_states[wbs][:trigger_status] = TRIGGER_STATUSES[:waiting_for_evidence]
        Rails.logger.debug("Timeline engine: WBS #{wbs} (#{rule['section']}) trigger unresolved - anchor_dates: #{anchor_dates.inspect}")
      end
    end

    def resolve_evidence_trigger(wbs, rule, evidence_index)
      trigger_meta = rule["trigger_meta"] || {}
      source_text = trigger_meta["source_text"] || ""

      if evidence_index
        evidence = find_trigger_evidence(evidence_index, source_text, rule)

        if evidence && evidence[:date]
          @activation_states[wbs][:trigger_status] = TRIGGER_STATUSES[:ready]
          @activation_states[wbs][:trigger_date] = parse_date(evidence[:date])
          @activation_states[wbs][:trigger_evidence] = evidence
        else
          @activation_states[wbs][:trigger_status] = TRIGGER_STATUSES[:waiting_for_evidence]
          @activation_states[wbs][:trigger_evidence] = evidence if evidence
        end
      else
        @activation_states[wbs][:trigger_status] = TRIGGER_STATUSES[:waiting_for_evidence]
      end
    end

    def resolve_user_action_trigger(wbs, rule, evidence_index)
      resolve_evidence_trigger(wbs, rule, evidence_index)
    end

    def find_trigger_evidence(evidence_index, source_text, rule)
      return nil unless evidence_index

      # Normalize trigger event name for matching
      trigger_event = source_text.downcase.strip

      # Map trigger text to anchor event names
      anchor_event_name = case trigger_event
      when /receipt.*preliminary.*title|preliminary.*title|title.*commitment/
        "receipt_of_preliminary_title"
      when /receipt.*title.*commitment|title.*commitment/
        "receipt_of_title_commitment"
      when /receipt.*inspection.*response|inspection.*response/
        "receipt_of_inspection_response"
      when /receipt.*hoa|hoa.*documents/
        "receipt_of_hoa_docs"
      when /receipt.*appraisal/
        "receipt_of_appraisal"
      else
        nil
      end

      # Try to extract anchor date using the same patterns as evidence_based_processor
      if anchor_event_name
        # Get text content from evidence_index (may be stored in instance variable)
        text_content = if evidence_index.respond_to?(:text_content)
          evidence_index.text_content
        elsif evidence_index.respond_to?(:instance_variable_get)
          evidence_index.instance_variable_get(:@normalized_text) ||
          evidence_index.instance_variable_get(:@text_content)
        else
          nil
        end

        if text_content
          anchor_dates = extract_anchor_dates_from_text(text_content, anchor_event_name)
          if anchor_dates && anchor_dates[:date]
            return {
              page: anchor_dates[:page] || 1,
              text: anchor_dates[:text] || source_text,
              date: anchor_dates[:date]
            }
          end
        end
      end

      # Fallback to keyword search
      keywords = extract_keywords(source_text)
      search_text = keywords.join(" ")

      if evidence_index.respond_to?(:search)
        match = evidence_index.search(search_text)&.first
      elsif evidence_index.respond_to?(:find_matches)
        matches = evidence_index.find_matches(search_text)
        match = matches&.first
      else
        match = nil
      end

      if match
        match_hash = match.is_a?(Hash) ? match : match.to_h
        {
          page: match_hash[:page] || match_hash["page"],
          bbox: match_hash[:bbox] || match_hash["bbox"],
          text: match_hash[:text] || match_hash["text"] || search_text,
          date: extract_date_from_text(match_hash[:text] || match_hash["text"] || search_text)
        }
      else
        nil
      end
    end

    def extract_anchor_dates_from_text(text_content, anchor_event_name)
      return nil unless text_content && anchor_event_name

      # Use the same patterns as evidence_based_processor
      anchor_patterns = {
        "receipt_of_preliminary_title" => [
          /preliminary\s+title\s+(?:commitment|report|received|delivered)\s+(?:on|date:?)?\s*(\d{1,2}[\/\-]\d{1,2}[\/\-]\d{2,4})/i,
          /(?:received|delivered|provided)\s+(?:preliminary\s+title|the\s+preliminary\s+title)\s+(?:on|date:?)?\s*(\d{1,2}[\/\-]\d{1,2}[\/\-]\d{2,4})/i,
          /title\s+commitment\s+(?:received|delivered|provided)\s+(?:on|date:?)?\s*(\d{1,2}[\/\-]\d{1,2}[\/\-]\d{2,4})/i,
          /receipt\s+of\s+preliminary\s+title\s+(?:on|date:?)?\s*(\d{1,2}[\/\-]\d{1,2}[\/\-]\d{2,4})/i
        ],
        "receipt_of_inspection_response" => [
          /inspection\s+response\s+(?:received|delivered)\s+(?:on|date:?)?\s*(\d{1,2}[\/\-]\d{1,2}[\/\-]\d{2,4})/i,
          /seller\s+response\s+to\s+inspection\s+(?:received|delivered)\s+(?:on|date:?)?\s*(\d{1,2}[\/\-]\d{1,2}[\/\-]\d{2,4})/i,
          /(?:received|delivered)\s+(?:inspection\s+response|the\s+inspection\s+response)\s+(?:on|date:?)?\s*(\d{1,2}[\/\-]\d{1,2}[\/\-]\d{2,4})/i,
          /receipt\s+of\s+inspection\s+response\s+(?:on|date:?)?\s*(\d{1,2}[\/\-]\d{1,2}[\/\-]\d{2,4})/i
        ]
      }

      patterns = anchor_patterns[anchor_event_name]
      return nil unless patterns

      patterns.each do |pattern|
        match = text_content.match(pattern)
        if match && match[1]
          date_str = match[1]
          parsed_date = DateCalculationService.parse_date(date_str)
          if parsed_date
            return {
              date: parsed_date.strftime("%m-%d-%Y"),
              text: match[0],
              page: 1
            }
          end
        end
      end

      nil
    end

    def extract_keywords(text)
      text.downcase
          .gsub(/[^\w\s]/, " ")
          .split(/\s+/)
          .select { |w| w.length > 3 }
          .first(5)
    end

    def extract_date_from_text(text)
      date_patterns = [
        /\b(\d{1,2}[-\/]\d{1,2}[-\/]\d{2,4})\b/,
        /\b(January|February|March|April|May|June|July|August|September|October|November|December)\s+\d{1,2},?\s+\d{4}\b/i
      ]

      date_patterns.each do |pattern|
        match = text.match(pattern)
        return match[1] if match
      end

      nil
    end

    def compute_deadline_date(trigger_date, days, computation_rule, timezone)
      return nil unless trigger_date.is_a?(Date) || trigger_date.is_a?(String)

      base_date = parse_date(trigger_date)
      return nil unless base_date

      case computation_rule
      when "A"
        if days.to_i <= 5
          # Use inclusive counting for Rule A <= 5 days to match CSV expectations
          add_business_days_inclusive(base_date, days.to_i)
        else
          add_calendar_days(base_date, days.to_i)
        end
      when "B"
        add_calendar_days(base_date, days.to_i)
      when "D"
        subtract_calendar_days(base_date, days.to_i)
      else
        add_calendar_days(base_date, days.to_i)
      end
    end

    def add_business_days_inclusive(base_date, days)
      # Count including the base date if it's a business day (inclusive counting)
      current_date = base_date
      days_added = 0

      while days_added < days
        if weekday?(current_date)
          days_added += 1
          return current_date if days_added == days
        end
        current_date += 1
      end

      current_date
    end

    def add_business_days(date, n)
      current = date
      added = 0

      while added < n
        current = current.next_day
        added += 1 if weekday?(current)
      end

      current
    end

    def weekday?(date)
      !date.saturday? && !date.sunday?
    end

    def add_calendar_days(date, n)
      # For calendar days, count from the day AFTER the base date (exclusive)
      # Day 1 = base_date + 1, so Day N = base_date + N
      # This matches DateCalculationService logic for Rule A > 5 days
      date + n
    end

    def subtract_calendar_days(date, n)
      date - n.days
    end

    def parse_date(date_value)
      return nil unless date_value

      if date_value.is_a?(Date)
        date_value
      elsif date_value.is_a?(String)
        Date.parse(date_value) rescue nil
      else
        nil
      end
    end

    def topological_order
      visited = Set.new
      result = []

      @trigger_dag.each_key do |wbs|
        visit_node(wbs, visited, result) unless visited.include?(wbs)
      end

      result
    end

    def visit_node(wbs, visited, result)
      return if visited.include?(wbs)

      node = @trigger_dag[wbs]
      return unless node

      dependency = node[:depends_on_wbs]
      if dependency && @trigger_dag[dependency]
        visit_node(dependency, visited, result) unless visited.include?(dependency)
      end

      visited.add(wbs)
      result << wbs
    end
  end
end
