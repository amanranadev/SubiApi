module Ai
  class ClauseTemplates
    TEMPLATES = {
      "hoa_seller_delivery" => {
        trigger: "mutual_acceptance",
        offset: { parse: true, default: { n: 10, unit: "business_days", direction: "after" } },
        responsible: "seller"
      },
      "hoa_buyer_review" => {
        trigger: "receipt_of_hoa_docs",
        offset: { parse: true, default: { n: 5, unit: "business_days", direction: "after" } },
        responsible: "buyer"
      },
      "loan_application" => {
        trigger: "mutual_acceptance",
        offset: { parse: true, default: { n: 5, unit: "business_days", direction: "after" } },
        responsible: "buyer"
      },
      "inspection_period" => {
        trigger: "mutual_acceptance",
        offset: { parse: true, default: { n: 10, unit: "business_days", direction: "after" } },
        responsible: "buyer"
      },
      "earnest_money_delivery" => {
        trigger: "mutual_acceptance",
        offset: { parse: true, default: { n: 2, unit: "business_days", direction: "after" } },
        responsible: "buyer"
      },
      "title_review" => {
        trigger: "receipt_of_title_commitment",
        offset: { parse: true, default: { n: 5, unit: "business_days", direction: "after" } },
        responsible: "buyer"
      },
      "appraisal_notice" => {
        trigger: "receipt_of_appraisal",
        offset: { parse: true, default: { n: 3, unit: "business_days", direction: "after" } },
        responsible: "buyer"
      }
    }.freeze

    def self.get_template(clause_type)
      TEMPLATES[clause_type.to_s]
    end

    def self.apply_template(clause_type, parsed_offset: nil)
      template = get_template(clause_type)
      return nil unless template

      offset = if parsed_offset
        parsed_offset
      else
        template[:offset][:default]
      end

      {
        clause_type: clause_type,
        trigger: template[:trigger],
        offset: offset,
        responsible: template[:responsible]
      }
    end
  end
end
