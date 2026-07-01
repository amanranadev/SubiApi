module Ai
  class FormDetector
    FORM_PATTERNS = {
      "21" => [
        /Form\s+21\b/i,
        /Residential\s+Purchase\s+and\s+Sale\s+Agreement/i,
        /Purchase\s+and\s+Sale\s+Agreement/i
      ],
      "22A" => [
        /Form\s+22A\b/i,
        /22A\s*\(Financing\)/i,
        /Financing\s+Contingency/i
      ],
      "35" => [
        /Form\s+35\b/i,
        /35\s*\(Inspection\)/i,
        /Inspection\s+Addendum/i
      ],
      "22T" => [
        /Form\s+22T\b/i,
        /22T\s*\(Title\s+Contingency\)/i,
        /Title\s+Contingency/i
      ],
      "22K" => [
        /Form\s+22K\b/i,
        /22K\s*\(Utilities\)/i
      ],
      "22VV" => [
        /Form\s+22VV\b/i,
        /22VV\s*\(HO\s+Insurance\)/i,
        /HO\s+Insurance/i
      ],
      "22D" => [
        /Form\s+22D\b/i,
        /22D\s*\(Optional\s+Clauses\)/i
      ],
      "22J" => [
        /Form\s+22J\b/i,
        /22J\s*\(Lead\s+Disclosure\)/i
      ],
      "22R" => [
        /Form\s+22R\b/i,
        /22R\s*\(Well\s+Addendum\)/i,
        /Well\s+Addendum/i
      ],
      "22S" => [
        /Form\s+22S\b/i,
        /22S\s*\(Septic\s+Addendum\)/i,
        /Septic\s+Addendum/i
      ],
      "22RA" => [
        /Form\s+22RA\b/i,
        /22RA\s*\(Attorney\s+Review\)/i,
        /Attorney\s+Review/i
      ],
      "35R" => [
        /Form\s+35R\b/i,
        /35R\s*\(Inspection\s+Response\)/i,
        /Inspection\s+Response/i
      ],
      "22EF" => [
        /Form\s+22EF\b/i,
        /22EF\s*\(Funds\s+Evidence\)/i,
        /Evidence\s+of\s+Funds/i,
        /Funds\s+Evidence/i
      ],
      "35F" => [
        /Form\s+35F\b/i,
        /35F\s*\(Feasibility\)/i,
        /Feasibility\s+Period/i,
        /Feasibility\s+Addendum/i
      ],
      "34" => [
        /Form\s+34\b/i,
        /Addendum\/Amendment\s+to\s+P[&]S/i,
        /ADDENDUM\s*\/\s*AMENDMENT\s+TO\s+PURCHASE\s+AND\s+SALE\s+AGREEMENT/i
      ],
      "36" => [
        /Form\s+36\b/i,
        /Counteroffer\s+Addendum/i,
        /COUNTEROFFER\s+ADDENDUM/i
      ]
    }.freeze

    def initialize(text_content, evidence_index)
      @text_content = text_content
      @evidence_index = evidence_index
    end

    def detect_forms
      detected = []
      versions = {}

      FORM_PATTERNS.each do |form_number, patterns|
        patterns.each do |pattern|
          if (match = @text_content.match(pattern))
            version = extract_version(match, form_number)

            detected << {
              form_number: form_number,
              confidence: calculate_form_confidence(match, form_number),
              position: match.begin(0),
              version: version,
              context: extract_form_context(match)
            }

            versions[form_number] = version if version
            break
          end
        end
      end

      addenda_forms = extract_addenda_forms
      detected.concat(addenda_forms)

      {
        forms: detected.uniq { |f| f[:form_number] },
        versions: versions,
        main_form: detect_main_form(detected)
      }
    end

    def extract_version(match, form_number)
      version_pattern = /Rev\.\s+(\d+\/\d+)/i

      context_start = [ match.begin(0) - 200, 0 ].max
      context_end = [ match.end(0) + 200, @text_content.length ].min
      context = @text_content[context_start...context_end]

      if (version_match = context.match(version_pattern))
        version_match[1]
      else
        nil
      end
    end

    def calculate_form_confidence(match, form_number)
      case form_number
      when "21"
        1.0
      when "22A", "35", "22T"
        0.9
      when "22EF", "35F"
        0.85
      else
        0.8
      end
    end

    def extract_form_context(match)
      start_pos = [ match.begin(0) - 100, 0 ].max
      end_pos = [ match.end(0) + 100, @text_content.length ].min
      @text_content[start_pos...end_pos].strip
    end

    def extract_addenda_forms
      forms = []

      addenda_pattern = /Addenda[:\s]+(.*?)(?:\n\n|\n[A-Z]|$)/i
      if (match = @text_content.match(addenda_pattern))
        addenda_text = match[1]

        addenda_text.scan(/(\d+[A-Z]+)\s*\([^)]*\)/i) do |form_match|
          form_number = form_match[0].upcase

          forms << {
            form_number: form_number,
            confidence: 0.85,
            position: match.begin(0),
            version: nil,
            context: addenda_text,
            source: "addenda_list"
          }
        end
      end

      forms
    end

    def detect_main_form(detected_forms)
      main_forms = detected_forms.select { |f| [ "21", "23" ].include?(f[:form_number]) }
      return nil if main_forms.empty?

      main_forms.max_by { |f| f[:confidence] }
    end
  end
end
