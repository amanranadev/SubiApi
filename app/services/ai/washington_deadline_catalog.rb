module Ai
  # Washington State NWMLS Deadline Catalog
  # Comprehensive catalog of all PSA deadlines organized by form
  # Each deadline defines: trigger, offset, rule, defaults, and extraction anchors
  class WashingtonDeadlineCatalog
    # Base PSA (Form 21) deadlines
    def self.form_21_deadlines
      [
        {
          deadline_key: "earnest_money_delivery",
          form_number: "21",
          section: "Specific Term 7",
          field_label: "Earnest Money Delivery Date",
          trigger_event: "mutual_acceptance",
          offset_rule: "A",
          default_days: 3,
          priority: "high",
          anchor_phrases: [ "earnest money", "delivery", "days after mutual acceptance" ],
          responsible: "buyer"
        },
        {
          deadline_key: "information_verification",
          form_number: "21",
          section: "15. Information Verification Period",
          field_label: "Information Verification Period",
          trigger_event: "mutual_acceptance",
          offset_rule: "A",
          default_days: 5,
          priority: "high",
          anchor_phrases: [ "information verification", "verification period" ],
          responsible: "buyer"
        },
        {
          deadline_key: "closing_date",
          form_number: "21",
          section: "Specific Term 11",
          field_label: "Closing Date",
          trigger_event: nil,  # Explicit date, not offset
          offset_rule: nil,
          default_days: nil,
          priority: "high",
          anchor_phrases: [ "closing date", "closing" ],
          responsible: nil
        },
        {
          deadline_key: "possession_date",
          form_number: "21",
          section: "Specific Term 12",
          field_label: "Possession Date",
          trigger_event: nil,  # Explicit date or "on closing"
          offset_rule: nil,
          default_days: nil,
          priority: "medium",
          anchor_phrases: [ "possession", "occupancy" ],
          responsible: nil
        },
        {
          deadline_key: "firpta_certification",
          form_number: "21",
          section: "FIRPTA",
          field_label: "FIRPTA Certification Delivery",
          trigger_event: "closing_date",
          offset_rule: "D",  # Days before closing
          default_days: 0,  # Usually on closing
          priority: "medium",
          anchor_phrases: [ "firpta", "certification" ],
          responsible: "seller"
        }
      ]
    end

    # Form 22A (Financing) deadlines
    def self.form_22a_deadlines
      [
        {
          deadline_key: "loan_application",
          form_number: "22A",
          section: "¶1(a) Loan Application",
          field_label: "Loan Application",
          trigger_event: "mutual_acceptance",
          offset_rule: "A",
          default_days: 5,
          priority: "high",
          anchor_phrases: [ "loan application", "application for financing" ],
          responsible: "buyer"
        },
        {
          deadline_key: "seller_notice_to_perform",
          form_number: "22A",
          section: "¶2(a)(i) Seller may give Notice to Perform",
          field_label: "Seller Notice to Perform",
          trigger_event: "mutual_acceptance",
          offset_rule: "A",
          default_days: 21,
          priority: "high",
          anchor_phrases: [ "notice to perform", "seller may give notice" ],
          responsible: "seller"
        },
        {
          deadline_key: "appraisal_low_notice",
          form_number: "22A",
          section: "¶3 Appraisal",
          field_label: "Appraisal Low Notice",
          trigger_event: "receipt_of_appraisal",
          offset_rule: "B",
          default_days: 3,
          priority: "medium",
          anchor_phrases: [ "appraisal", "low notice" ],
          responsible: "buyer",
          dependency: "receipt_of_appraisal"
        },
        {
          deadline_key: "seller_response_to_appraisal",
          form_number: "22A",
          section: "¶3 Appraisal",
          field_label: "Seller Response to Appraisal Low",
          trigger_event: "appraisal_low_notice",
          offset_rule: "B",
          default_days: 3,
          priority: "medium",
          anchor_phrases: [ "seller response", "appraisal low" ],
          responsible: "seller",
          dependency: "appraisal_low_notice"
        }
      ]
    end

    # Form 22D (HOA) deadlines
    def self.form_22d_deadlines
      [
        {
          deadline_key: "hoa_seller_delivery",
          form_number: "22D",
          section: "¶8 HOA – Seller delivery",
          field_label: "HOA Seller Delivery",
          trigger_event: "mutual_acceptance",
          offset_rule: "A",
          default_days: 10,  # Fixed: was 12, should be 10 per legacy
          priority: "medium",
          anchor_phrases: [ "hoa", "seller delivery", "association documents" ],
          responsible: "seller"
        },
        {
          deadline_key: "hoa_buyer_review",
          form_number: "22D",
          section: "¶8 HOA – Buyer review",
          field_label: "HOA Buyer Review Period",
          trigger_event: "receipt_of_hoa_docs",
          offset_rule: "B",
          default_days: 5,
          priority: "medium",
          anchor_phrases: [ "hoa", "buyer review", "disapproval" ],
          responsible: "buyer",
          dependency: "receipt_of_hoa_docs"
        },
        {
          deadline_key: "hoa_buyer_disapproval",
          form_number: "22D",
          section: "¶8 HOA – Buyer disapproval",
          field_label: "HOA Buyer Disapproval Deadline",
          trigger_event: "receipt_of_hoa_docs",
          offset_rule: "B",
          default_days: 5,
          priority: "medium",
          anchor_phrases: [ "hoa", "disapproval", "terminate" ],
          responsible: "buyer",
          dependency: "receipt_of_hoa_docs"
        }
      ]
    end

    # Form 22K (Utilities) deadlines
    def self.form_22k_deadlines
      [
        {
          deadline_key: "utilities_agreement",
          form_number: "22K",
          section: "Term A / ¶1 agreement period",
          field_label: "Utilities Agreement",
          trigger_event: "mutual_acceptance",
          offset_rule: "A",
          default_days: 5,
          priority: "medium",
          anchor_phrases: [ "utilities", "agreement period", "provider disclosure" ],
          responsible: "buyer"
        },
        {
          deadline_key: "utilities_provider_disclosure",
          form_number: "22K",
          section: "Term A",
          field_label: "Utilities Provider Disclosure",
          trigger_event: "mutual_acceptance",
          offset_rule: "A",
          default_days: 5,
          priority: "low",
          anchor_phrases: [ "utilities", "provider disclosure" ],
          responsible: "seller"
        }
      ]
    end

    # Form 22VV (Insurance) deadlines
    def self.form_22vv_deadlines
      [
        {
          deadline_key: "insurance_application",
          form_number: "22VV",
          section: "¶2 Application",
          field_label: "Insurance Application",
          trigger_event: "mutual_acceptance",
          offset_rule: "A",
          default_days: 5,
          priority: "high",
          anchor_phrases: [ "insurance application", "apply for insurance" ],
          responsible: "buyer"
        },
        {
          deadline_key: "insurance_waiver",
          form_number: "22VV",
          section: "¶2 Contingency deemed waived",
          field_label: "Insurance Contingency Waiver",
          trigger_event: "mutual_acceptance",
          offset_rule: "B",
          default_days: 15,
          priority: "high",
          anchor_phrases: [ "contingency", "deemed satisfied", "deemed waived", "unless within", "15 days", "¶2" ],
          responsible: "buyer"
        },
        {
          deadline_key: "insurance_inability_notice",
          form_number: "22VV",
          section: "¶2 Inability notice",
          field_label: "Insurance Inability Notice",
          trigger_event: "mutual_acceptance",
          offset_rule: "A",
          default_days: 5,
          priority: "medium",
          anchor_phrases: [ "insurance", "inability", "unable to obtain" ],
          responsible: "buyer"
        }
      ]
    end

    # Form 35 (Inspection) deadlines
    def self.form_35_deadlines
      [
        {
          deadline_key: "initial_inspection_period",
          form_number: "35",
          section: "¶3 Initial inspection period",
          field_label: "Initial Inspection Period",
          trigger_event: "mutual_acceptance",
          offset_rule: "A",
          default_days: 10,
          priority: "high",
          anchor_phrases: [ "initial inspection", "inspection period" ],
          responsible: "buyer"
        },
        {
          deadline_key: "seller_response_to_repairs",
          form_number: "35",
          section: "¶4 Seller response",
          field_label: "Seller Response to Repair Request",
          trigger_event: "buyer_repair_request",
          offset_rule: "B",
          default_days: 3,
          priority: "high",
          anchor_phrases: [ "seller response", "repair request" ],
          responsible: "seller",
          dependency: "buyer_repair_request"
        },
        {
          deadline_key: "buyer_reply_to_seller_response",
          form_number: "35",
          section: "¶4 Buyer reply",
          field_label: "Buyer Reply to Seller Response",
          trigger_event: "seller_response_to_repairs",
          offset_rule: "B",
          default_days: 3,
          priority: "high",
          anchor_phrases: [ "buyer reply", "seller response" ],
          responsible: "buyer",
          dependency: "seller_response_to_repairs"
        },
        {
          deadline_key: "repair_completion",
          form_number: "35",
          section: "¶5 Repairs completion",
          field_label: "Repair Completion Deadline",
          trigger_event: "closing_date",
          offset_rule: "D",
          default_days: 0,  # Usually on or before closing
          priority: "medium",
          anchor_phrases: [ "repair completion", "repairs completed" ],
          responsible: "seller",
          dependency: "closing_date"
        }
      ]
    end

    # Form 22T (Title) deadlines
    def self.form_22t_deadlines
      [
        {
          deadline_key: "title_buyer_review",
          form_number: "22T",
          section: "¶1 Title review",
          field_label: "Title Buyer Review Period",
          trigger_event: "receipt_of_title_commitment",
          offset_rule: "B",
          default_days: 5,
          priority: "high",
          anchor_phrases: [ "title", "buyer review", "preliminary title" ],
          responsible: "buyer",
          dependency: "receipt_of_title_commitment"
        },
        {
          deadline_key: "title_buyer_termination",
          form_number: "22T",
          section: "¶2 Buyer termination",
          field_label: "Title Buyer Termination Deadline",
          trigger_event: "receipt_of_title_commitment",
          offset_rule: "B",
          default_days: 5,
          priority: "high",
          anchor_phrases: [ "title", "termination", "objection" ],
          responsible: "buyer",
          dependency: "receipt_of_title_commitment"
        },
        {
          deadline_key: "title_seller_cure",
          form_number: "22T",
          section: "¶3 Seller cure",
          field_label: "Title Seller Cure Period",
          trigger_event: "title_buyer_termination",
          offset_rule: "B",
          default_days: 5,
          priority: "medium",
          anchor_phrases: [ "title", "seller cure" ],
          responsible: "seller",
          dependency: "title_buyer_termination"
        }
      ]
    end

    # Form 22J (Lead-based Paint) deadlines
    def self.form_22j_deadlines
      [
        {
          deadline_key: "lead_inspection",
          form_number: "22J",
          section: "Inspection",
          field_label: "Lead-based Paint Inspection",
          trigger_event: "mutual_acceptance",
          offset_rule: "A",
          default_days: 10,
          priority: "medium",
          anchor_phrases: [ "lead", "inspection" ],
          responsible: "buyer"
        },
        {
          deadline_key: "lead_disapproval",
          form_number: "22J",
          section: "Disapproval",
          field_label: "Lead-based Paint Disapproval",
          trigger_event: "lead_inspection",
          offset_rule: "B",
          default_days: 3,
          priority: "medium",
          anchor_phrases: [ "lead", "disapproval" ],
          responsible: "buyer",
          dependency: "lead_inspection"
        },
        {
          deadline_key: "lead_rescission",
          form_number: "22J",
          section: "Rescission",
          field_label: "Lead-based Paint Rescission Period",
          trigger_event: "mutual_acceptance",
          offset_rule: "A",
          default_days: 10,
          priority: "medium",
          anchor_phrases: [ "lead", "rescission" ],
          responsible: "buyer"
        }
      ]
    end

    # All deadlines (comprehensive list)
    def self.all_deadlines
      form_21_deadlines +
      form_22a_deadlines +
      form_22d_deadlines +
      form_22k_deadlines +
      form_22vv_deadlines +
      form_35_deadlines +
      form_22t_deadlines +
      form_22j_deadlines
    end

    def self.find_by_key(deadline_key)
      all_deadlines.find { |d| d[:deadline_key] == deadline_key.to_sym || d[:deadline_key].to_s == deadline_key.to_s }
    end

    def self.find_by_form(form_number)
      all_deadlines.select { |d| d[:form_number] == form_number.to_s }
    end

    def self.find_by_trigger(trigger_event)
      all_deadlines.select { |d| d[:trigger_event] == trigger_event.to_s }
    end

    def self.find_unresolved_dependencies(known_events)
      # Find deadlines that depend on events not yet known
      all_deadlines.select do |d|
        d[:dependency] && !known_events.include?(d[:dependency].to_s)
      end
    end
  end
end
