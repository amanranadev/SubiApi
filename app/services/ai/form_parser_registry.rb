module Ai
  class FormParserRegistry
    def initialize
      @parsers = {}
      register_default_parsers
    end

    def register_parser(form_number, parser_class)
      @parsers[form_number.to_s.upcase] = parser_class
    end

    def parse_form(form_number, form_text, evidence_index, deadline_engine)
      parser_class = find_parser(form_number)

      if parser_class
        parser = parser_class.new(form_text, evidence_index, deadline_engine)
        parser.parse
      else
        parse_generic_form(form_number, form_text, evidence_index, deadline_engine)
      end
    end

    def detect_form(text)
      @parsers.keys.each do |form_num|
        return form_num if text.match?(/\bForm\s+#{form_num}\b/i)
      end
      nil
    end

    private

    def register_default_parsers
      register_parser("22A", Form22AParser)
      register_parser("35", Form35Parser)
      register_parser("22K", Form22KParser)
      register_parser("22VV", Form22VVParser)
      register_parser("22T", Form22TParser)
    end

    def find_parser(form_number)
      normalized = form_number.to_s.upcase.gsub(/[^A-Z0-9]/, "")
      @parsers[normalized]
    end

    def parse_generic_form(form_number, form_text, evidence_index, deadline_engine)
      {
        form_number: form_number,
        form_name: "Form #{form_number}",
        tasks: [],
        clauses: [],
        confidence: 0.5
      }
    end
  end

  class BaseFormParser
    def initialize(form_text, evidence_index, deadline_engine)
      @form_text = form_text
      @evidence_index = evidence_index
      @deadline_engine = deadline_engine
    end

    def parse
      {
        form_number: form_number,
        form_name: form_name,
        tasks: extract_tasks,
        clauses: extract_clauses,
        confidence: 0.8
      }
    end

    protected

    def form_number
      raise NotImplementedError
    end

    def form_name
      "Form #{form_number}"
    end

    def extract_tasks
      []
    end

    def extract_clauses
      []
    end

    def find_days_in_context(context)
      numbers = @evidence_index.find_numbers_in_context(context)
      numbers.select { |n| n[:is_days] }.map { |n| n[:number] }.first
    end
  end

  class Form22AParser < BaseFormParser
    def form_number
      "22A"
    end

    def extract_tasks
      tasks = []

      loan_app_days = find_days_in_context("loan application")
      if loan_app_days
        tasks << {
          task_name: "Loan Application",
          clause_type: "loan_application",
          trigger: "mutual_acceptance",
          offset: { n: loan_app_days, unit: "business_days", direction: "after" },
          responsible: "buyer"
        }
      end

      seller_notice_days = find_days_in_context("seller may give notice to perform")
      if seller_notice_days
        tasks << {
          task_name: "Seller Notice to Perform",
          clause_type: "seller_notice_to_perform",
          trigger: "mutual_acceptance",
          offset: { n: seller_notice_days, unit: "calendar_days", direction: "after" },
          responsible: "seller"
        }
      end

      tasks
    end
  end

  class Form35Parser < BaseFormParser
    def form_number
      "35"
    end

    def extract_tasks
      tasks = []

      inspection_days = find_days_in_context("inspection period")
      if inspection_days
        tasks << {
          task_name: "Initial Inspection Period",
          clause_type: "inspection_period",
          trigger: "mutual_acceptance",
          offset: { n: inspection_days, unit: "business_days", direction: "after" },
          responsible: "buyer"
        }
      end

      additional_days = find_days_in_context("additional inspections")
      if additional_days
        tasks << {
          task_name: "Additional Inspection Notice",
          clause_type: "inspection_period",
          trigger: "buyer_notice_to_seek_additional_inspections",
          offset: { n: additional_days, unit: "business_days", direction: "after" },
          responsible: "buyer"
        }
      end

      tasks
    end
  end

  class Form22KParser < BaseFormParser
    def form_number
      "22K"
    end

    def extract_tasks
      tasks = []

      agreement_days = find_days_in_context("agree re utilities")
      if agreement_days
        tasks << {
          task_name: "Utilities Agreement",
          clause_type: "utilities_agreement",
          trigger: "mutual_acceptance",
          offset: { n: agreement_days, unit: "business_days", direction: "after" },
          responsible: "buyer"
        }
      end

      tasks
    end
  end

  class Form22VVParser < BaseFormParser
    def form_number
      "22VV"
    end

    def extract_tasks
      tasks = []

      application_days = find_days_in_context("apply for insurance")
      if application_days
        tasks << {
          task_name: "Homeowner Insurance Application",
          clause_type: "insurance_application",
          trigger: "mutual_acceptance",
          offset: { n: application_days, unit: "business_days", direction: "after" },
          responsible: "buyer"
        }
      end

      tasks
    end
  end

  class Form22TParser < BaseFormParser
    def form_number
      "22T"
    end

    def extract_tasks
      tasks = []

      review_days = find_days_in_context("buyer review")
      if review_days
        tasks << {
          task_name: "Title Review",
          clause_type: "title_review",
          trigger: "receipt_of_title_commitment",
          offset: { n: review_days, unit: "business_days", direction: "after" },
          responsible: "buyer"
        }
      end

      tasks
    end
  end
end
