module Ai
  class StateKnowledgePack
    attr_reader :state, :version

    def initialize(state: "WA", version: nil)
      @state = state
      @version = version
      @form_registry = {}
      @clause_library = {}
      load_washington_pack if state == "WA"
    end

    def register_form(form_number, form_config)
      @form_registry[form_number.to_s.upcase] = form_config
    end

    def get_form_config(form_number)
      @form_registry[form_number.to_s.upcase]
    end

    def register_clause(form_number, clause_id, clause_config)
      key = "#{form_number.to_s.upcase}::#{clause_id}"
      @clause_library[key] = clause_config
    end

    def get_clause_config(form_number, clause_id)
      key = "#{form_number.to_s.upcase}::#{clause_id}"
      @clause_library[key]
    end

    def find_clauses_for_form(form_number)
      @clause_library.select { |k, v| k.start_with?("#{form_number.to_s.upcase}::") }
    end

    def resolve_default(filled_value, default_value, clause_config)
      return filled_value if filled_value.present? && filled_value != "___"

      # prefer explicit default_value argument, otherwise clause_config default_days
      return default_value if default_value.present?
      return clause_config[:default_days] if clause_config && clause_config[:default_days]

      nil
    end

    private

    def load_washington_pack
      load_form_21_config
      load_form_22a_config
      load_form_35_config
      load_form_22t_config
      load_form_22k_config
      load_form_22vv_config
      load_form_22d_config
      load_form_22r_config
      load_form_22s_config
      load_form_22ef_config
      load_form_35f_config
    end

    def load_form_21_config
      register_form("21", {
        name: "Form 21",
        full_name: "Residential Purchase and Sale Agreement",
        version_pattern: /Rev\.\s+(\d+\/\d+)/i,
        fields: {
          contract_date: {
            label: "Date",
            pattern: /Date[:\s]+([A-Z][a-z]+\s+\d{1,2},?\s+\d{4})|Date[:\s]+([0-9]{1,2}[\/-][0-9]{1,2}[\/-][0-9]{2,4}\s*[0-9]{0,2})/i,
            source: "filled_field",
            required: false
          },
          offer_expiration_date: {
            label: "Offer Expiration Date",
            pattern: /Offer\s+Expiration\s+Date[:\s]*([0-9]{1,2}[\/-][0-9]{1,2}[\/-][0-9]{4})/i,
            source: "filled_field",
            required: false
          },
          earnest_money_delivery: {
            label: "Earnest Money Delivery Date",
            # Match filled number OR blank with default: "3 days" or "_____ days (2 days if not filled in)"
            pattern: /Delivery\s+Date\s+(\d+)\s+days?\s+after\s+mutual\s+acceptance|Earnest\s+Money.*?Delivery\s+Date\s+(?:(\d+)|_____)\s+days?\s+(?:after\s+mutual\s+acceptance|\(2\s+days\s+if\s+not\s+filled\s+in\))/i,
            source: "filled_field",
            default_days: 3,
            offset_rule: "A",
            trigger_event: "mutual_acceptance",
            value_capture_group: 1
          },
          closing_date: {
            label: "Closing Date",
            pattern: /Closing\s+Date[:\s]*([0-9]{1,2}[\/-][0-9]{1,2}[\/-][0-9]{4})/i,
            source: "filled_field",
            required: true
          },
          possession_date: {
            label: "Possession Date",
            pattern: /Possession\s+Date[:\s]*(?:on\s+Closing|Other\s*:?\s*([0-9]{1,2}[\/-][0-9]{1,2}[\/-][0-9]{4}))/i,
            source: "filled_field",
            default: "on Closing"
          },
          information_verification: {
            label: "Information Verification Period",
            # Match filled number OR blank with default: "5 days" or "Expires _____ days (5 days if not filled in)"
            pattern: /Information\s+Verification.*?Expires\s+(\d+)\s+days?\s+after\s+mutual\s+acceptance|15\.\s*Information\s+Verification.*?Expires\s+(?:(\d+)|_____)\s+days?\s+(?:after\s+mutual\s+acceptance|\(5\s+days\s+if\s+not\s+filled\s+in\))/i,
            source: "filled_field",
            default_days: 5,
            offset_rule: "A",
            trigger_event: "mutual_acceptance",
            value_capture_group: 1
          },
          addenda_list: {
            label: "Addenda",
            pattern: /Addenda[:\s]+(.*?)(?:\n\n|\n[A-Z]|$)/i,
            source: "filled_field",
            extract_forms: true
          }
        }
      })

      register_clause("21", "earnest_money_delivery", {
        field_label: "Earnest Money Delivery Date",
        patterns: [
          /Delivery\s+Date\s+(\d+)\s+days?\s+after\s+mutual\s+acceptance/i,
          /(\d+)\s+days?\s+\(2\s+days\s+if\s+not\s+filled\s+in\)/i
        ],
        deadline_type: "relative",
        default_days: 2,
        offset_rule: "A",
        trigger_event: "mutual_acceptance",
        responsible: "buyer",
        priority: "high"
      })

      register_clause("21", "information_verification", {
        field_label: "Information Verification Period",
        patterns: [
          /Expires\s+(\d+)\s+days?\s+after\s+mutual\s+acceptance/i,
          /(\d+)\s+days?\s+\(10\s+days\s+if\s+not\s+filled\s+in\)/i
        ],
        deadline_type: "relative",
        default_days: 10,
        offset_rule: "A",
        trigger_event: "mutual_acceptance",
        responsible: "buyer",
        priority: "medium"
      })
    end

    def load_form_22a_config
      register_form("22A", {
        name: "Form 22A",
        full_name: "Financing Contingency",
        fields: {
          loan_application: {
            label: "Loan Application",
            # Match filled number OR blank with default: "5 days" or "_____ days (5 days if not filled in)"
            pattern: /apply\s+for\s+loan.*?(?:(\d+)|_____)\s+days?\s+(?:after\s+mutual\s+acceptance|\(5\s+days\s+if\s+not\s+filled\s+in\))/i,
            source: "body_clause",
            default_days: 5,
            offset_rule: "A",
            trigger_event: "mutual_acceptance"
          },
          seller_notice_to_perform: {
            label: "Seller Notice to Perform",
            # Match filled number OR spaced digits like "2_1_______" (normalized to "21") OR blank with default
            pattern: /Seller\s+may\s+give\s+Notice\s+to\s+Perform.*?(?:(\d+)|_____)\s+days?\s+(?:after\s+mutual\s+acceptance|\(21\s+days\s+if\s+not\s+filled\s+in\))/i,
            source: "body_clause",
            default_days: 21,
            offset_rule: "A",
            trigger_event: "mutual_acceptance"
          }
        }
      })

      register_clause("22A", "loan_application", {
        field_label: "Loan Application",
        patterns: [
          /apply\s+for\s+loan.*?(\d+)\s+days?\s+after\s+mutual\s+acceptance/i,
          /(\d+)\s+days?\s+\(5\s+days\s+if\s+blank\)/i
        ],
        deadline_type: "relative",
        default_days: 5,
        offset_rule: "A",
        trigger_event: "mutual_acceptance",
        responsible: "buyer",
        priority: "high"
      })
    end

    def load_form_35_config
      register_form("35", {
        name: "Form 35",
        full_name: "Inspection Addendum",
        fields: {
          initial_inspection_period: {
            label: "Initial Inspection Period",
            pattern: /within\s+(\d+)\s+days?\s+\(10\s+days\s+if\s+not\s+filled\s+in\)|within\s+(\d+)\s+days?\s+\((\d+)\s+days\s+if\s+not\s+filled\s+in\)/i,
            source: "body_clause",
            default_days: 10,
            offset_rule: "A",
            value_capture_group: 1
          },
          additional_inspections: {
            label: "Additional Inspections",
            pattern: /(\d+)\s+days?\s+if\s+not\s+filled\s+in\)\s+after\s+giving\s+the\s+notice/i,
            source: "body_clause",
            default_days: 5,
            offset_rule: "B",
            trigger_event: "buyer_notice_to_seek_additional_inspections"
          },
          seller_response: {
            label: "Seller Response to Repairs",
            pattern: /Seller\s+shall\s+have.*?(\d+)\s+days?\s+\(3\s+days\s+if\s+not\s+filled\s+in\)/i,
            source: "body_clause",
            default_days: 3,
            offset_rule: "B"
          },
          repairs_complete: {
            label: "Repairs Complete",
            pattern: /no\s+fewer\s+than\s+(\d+)\s+days?\s+\(3\s+days\s+if\s+not\s+filled\s+in\)\s+prior\s+to\s+the\s+Closing\s+Date/i,
            source: "body_clause",
            default_days: 3,
            offset_rule: "D"
          }
        }
      })

      register_clause("35", "initial_inspection", {
        field_label: "Initial Inspection Period",
        patterns: [
          /within\s+(\d+)\s+days?\s+\(10\s+days\s+if\s+not\s+filled\s+in\)/i,
          /Initial\s+Inspection\s+Period.*?(\d+)\s+days?/i
        ],
        deadline_type: "relative",
        default_days: 10,
        offset_rule: "A",
        trigger_event: "mutual_acceptance",
        responsible: "buyer",
        priority: "high"
      })

      register_clause("35", "additional_inspections", {
        field_label: "Additional Inspections",
        patterns: [
          /(\d+)\s+days?\s+if\s+not\s+filled\s+in\)\s+after\s+giving\s+the\s+notice/i,
          /additional\s+time.*?(\d+)\s+days?/i
        ],
        deadline_type: "relative",
        default_days: 5,
        offset_rule: "B",
        trigger_event: "buyer_notice_to_seek_additional_inspections",
        responsible: "buyer",
        priority: "high"
      })
    end

    def load_form_22t_config
      register_form("22T", {
        name: "Form 22T",
        full_name: "Title Contingency",
        fields: {
          title_review: {
            label: "Title Review",
            pattern: /Buyer\s+must\s+review.*?(\d+)\s+days?/i,
            source: "body_clause",
            default_days: 5,
            offset_rule: "B",
            trigger_event: "receipt_of_title_commitment"
          }
        }
      })
    end

    def load_form_22k_config
      register_form("22K", {
        name: "Form 22K",
        full_name: "Utilities",
        fields: {
          utilities_agreement: {
            label: "Utilities Agreement",
            pattern: /agree\s+re\s+utilities.*?(?:(\d+)|_____)\s+days?\s+(?:after\s+mutual\s+acceptance|\(5\s+days\s+if\s+not\s+filled\s+in\))/i,
            source: "body_clause",
            default_days: 5,
            offset_rule: "A",
            trigger_event: "mutual_acceptance"
          }
        }
      })
    end

    def load_form_22vv_config
      register_form("22VV", {
        name: "Form 22VV",
        full_name: "HO Insurance",
        fields: {
          insurance_application: {
            label: "Insurance Application",
            # Match "Buyer shall make application ... within ... days ... mutual acceptance"
            # This is the 5-day deadline, distinct from the 15-day waiver deadline
            # Pattern matches: "within ___ days (5 days if not filled in) of mutual acceptance"
            pattern: /(?:Buyer\s+shall\s+make\s+application|apply\s+for\s+insurance).*?within.*?(?:(\d+)|_____)\s+days?\s+(?:of\s+mutual\s+acceptance|after\s+mutual\s+acceptance|\(5\s+days\s+if\s+not\s+filled\s+in\))/i,
            source: "body_clause",
            default_days: 5,
            offset_rule: "A",
            trigger_event: "mutual_acceptance"
          },
          insurance_waiver: {
            label: "Insurance Contingency Waiver",
            # Match "contingency shall be deemed satisfied (waived), unless within ... days ... mutual acceptance"
            # This is the 15-day deadline, distinct from the 5-day application deadline
            # Pattern matches: "unless within ___ days (15 days if not filled in) of mutual acceptance"
            # REQUIRES the "(15 days if not filled in)" anchor to avoid matching unrelated numbers
            # Anchored to ¶2 to prevent matching other clauses
            pattern: /
              (?:\b¶\s*2\b|\b2\.\b)
              .{0,250}?
              contingency.{0,200}?
              deemed\s+(?:satisfied|waived).{0,200}?
              unless\s+within.{0,80}?
              (?:(\d{1,2})|_____)\s+days?
              .{0,120}?
              (?:\(15\s+days\s+if\s+not\s+filled\s+in\))
              .{0,100}?
              (?:of\s+)?mutual\s+acceptance
            /ix,
            source: "body_clause",
            default_days: 15,
            offset_rule: "B",
            trigger_event: "mutual_acceptance"
          }
        }
      })
    end

    def load_form_22d_config
      register_form("22D", {
        name: "Form 22D",
        full_name: "Optional Clauses",
        fields: {
          hoa_delivery: {
            label: "HOA Seller Delivery",
            pattern: /HOA.*?Seller.*?delivery.*?(?:(\d+)|_____)\s+days?\s+(?:after\s+mutual\s+acceptance|\(12\s+days\s+if\s+not\s+filled\s+in\))/i,
            source: "body_clause",
            default_days: 12,
            offset_rule: "A",
            trigger_event: "mutual_acceptance"
          }
        }
      })
    end

    def load_form_22r_config
      register_form("22R", {
        name: "Form 22R",
        full_name: "Well Addendum",
        fields: {
          well_documents_review: {
            label: "Well Documents Review Period",
            pattern: /well\s+documents.*?within\s+(?:(\d+)|_____)\s+days?\s+(?:of\s+mutual\s+acceptance|\(10\s+days\s+if\s+not\s+filled\s+in\))/i,
            source: "body_clause",
            default_days: 10,
            offset_rule: "A",
            trigger_event: "mutual_acceptance"
          },
          well_documents_disapproval: {
            label: "Well Documents Disapproval Period",
            pattern: /notice\s+of\s+disapproval.*?within\s+(?:(\d+)|_____)\s+days?\s+(?:of\s+receipt|\(5\s+days\s+if\s+not\s+filled\s+in\))/i,
            source: "body_clause",
            default_days: 5,
            offset_rule: "A",
            trigger_event: "receipt_of_well_documents"
          },
          water_quality_contingency: {
            label: "Water Quality Contingency",
            pattern: /water\s+quality\s+contingency.*?within\s+(?:(\d+)|_____)\s+days?\s+(?:of\s+mutual\s+acceptance|\(15\s+days\s+if\s+not\s+filled\s+in\))/i,
            source: "body_clause",
            default_days: 15,
            offset_rule: "A",
            trigger_event: "mutual_acceptance"
          },
          water_quantity_contingency: {
            label: "Water Quantity Contingency",
            pattern: /water\s+quantity\s+contingency.*?within\s+(?:(\d+)|_____)\s+days?\s+(?:of\s+mutual\s+acceptance|\(15\s+days\s+if\s+not\s+filled\s+in\))/i,
            source: "body_clause",
            default_days: 15,
            offset_rule: "A",
            trigger_event: "mutual_acceptance"
          }
        }
      })
    end

    def load_form_22s_config
      register_form("22S", {
        name: "Form 22S",
        full_name: "Septic Addendum",
        fields: {
          septic_inspection_report: {
            label: "Septic Inspection Report Delivery",
            pattern: /inspection\s+report.*?within\s+(?:(\d+)|_____)\s+days?\s+(?:of\s+mutual\s+acceptance|\(10\s+days\s+if\s+not\s+filled\s+in\))/i,
            source: "body_clause",
            default_days: 10,
            offset_rule: "A",
            trigger_event: "mutual_acceptance"
          },
          septic_inspection_disapproval: {
            label: "Septic Inspection Disapproval Period",
            pattern: /notice\s+of\s+disapproval.*?within\s+(?:(\d+)|_____)\s+days?\s+(?:after\s+receipt|\(5\s+days\s+if\s+not\s+filled\s+in\))/i,
            source: "body_clause",
            default_days: 5,
            offset_rule: "A",
            trigger_event: "receipt_of_septic_inspection"
          }
        }
      })
    end

    def load_form_22ef_config
      register_form("22EF", {
        name: "Form 22EF",
        full_name: "Evidence of Funds",
        fields: {
          evidence_of_funds: {
            label: "Evidence of Funds",
            pattern: /Evidence\s+of\s+Funds.*?(?:(\d+)|_____)\s+days?\s+(?:after\s+mutual\s+acceptance|of\s+mutual\s+acceptance|\(3\s+days\s+if\s+not\s+filled\s+in\))/i,
            source: "body_clause",
            default_days: 3,
            offset_rule: "A",
            trigger_event: "mutual_acceptance"
          }
        }
      })

      register_clause("22EF", "evidence_of_funds", {
        field_label: "Evidence of Funds",
        patterns: [
          /Evidence\s+of\s+Funds.*?(?:(\d+)|_____)\s+days?\s+(?:after\s+mutual\s+acceptance|\(3\s+days\s+if\s+not\s+filled\s+in\))/i
        ],
        deadline_type: "relative",
        default_days: 3,
        offset_rule: "A",
        trigger_event: "mutual_acceptance",
        responsible: "buyer",
        priority: "high"
      })
    end

    def load_form_35f_config
      register_form("35F", {
        name: "Form 35F",
        full_name: "Feasibility Addendum",
        fields: {
          feasibility_period: {
            label: "Feasibility Period",
            pattern: /Feasibility\s+Expiration.*?(?:(\d+)|_____)\s+days?\s+(?:after\s+mutual\s+acceptance|of\s+mutual\s+acceptance|\(20\s+days\s+if\s+not\s+filled\s+in\))/i,
            source: "body_clause",
            default_days: 20,
            offset_rule: "A",
            trigger_event: "mutual_acceptance"
          }
        }
      })

      register_clause("35F", "feasibility_period", {
        field_label: "Feasibility Period",
        patterns: [
          /Feasibility\s+Expiration.*?(?:(\d+)|_____)\s+days?\s+(?:after\s+mutual\s+acceptance|\(20\s+days\s+if\s+not\s+filled\s+in\))/i,
          /Buyer\s+must\s+determine\s+suitability.*?(?:(\d+)|_____)\s+days?\s+after\s+mutual\s+acceptance/i
        ],
        deadline_type: "relative",
        default_days: 20,
        offset_rule: "A",
        trigger_event: "mutual_acceptance",
        responsible: "buyer",
        priority: "medium"
      })
    end
  end
end
