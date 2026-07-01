module Ai
  class DocumentSegmenter
    DETERMINISTIC_MARKERS = {
      main_psa: [
        /Form\s+21\b/i,
        /Residential\s+Purchase\s+and\s+Sale\s+Agreement/i,
        /Purchase\s+and\s+Sale\s+Agreement/i
      ],
      addenda: [
        /Form\s+22[A-Z]+\b/i,
        /Form\s+35\b/i,
        /Addenda\s*:/i,
        /Addendum\s*:/i
      ],
      form_22a: [
        /Form\s+22A\b/i,
        /Financing\s+Contingency/i
      ],
      form_35: [
        /Form\s+35\b/i,
        /Inspection\s+Contingency/i
      ],
      form_22k: [
        /Form\s+22K\b/i,
        /Utilities/i
      ],
      form_22vv: [
        /Form\s+22VV\b/i,
        /HO\s+Insurance/i
      ],
      form_22t: [
        /Form\s+22T\b/i,
        /Title\s+Contingency/i
      ],
      authentic_sign: [
        /Authentisign\s+ID:/i
      ]
    }.freeze

    def initialize(text_content, evidence_index)
      @text_content = text_content
      @evidence_index = evidence_index
      @segments = []
    end

    def segment
      identify_main_psa
      identify_addenda
      self
    end

    def segments
      @segments
    end

    def each(&block)
      @segments.each(&block)
    end

    def get_section_hint(position)
      @segments.each do |segment|
        return segment[:section_type] if position >= segment[:start] && position <= segment[:end]
      end
      "Main PSA"
    end

    def main_psa_text
      main_segment = @segments.find { |s| s[:type] == :main_psa }
      main_segment ? main_segment[:text] : @text_content
    end

    def addenda_text
      @segments.select { |s| s[:type] == :addenda }.map { |s| s[:text] }.join("\n\n")
    end

    def form_text(form_number)
      form_segment = @segments.find { |s| s[:form_number] == form_number }
      form_segment ? form_segment[:text] : nil
    end

    private

    def identify_main_psa
      main_start = find_first_marker(DETERMINISTIC_MARKERS[:main_psa])
      addenda_start = find_first_marker(DETERMINISTIC_MARKERS[:addenda])

      if main_start && addenda_start && addenda_start > main_start
        main_end = addenda_start
      elsif main_start
        main_end = find_end_of_section(main_start)
      else
        main_start = 0
        main_end = find_first_marker(DETERMINISTIC_MARKERS[:addenda]) || @text_content.length
      end

      @segments << {
        type: :main_psa,
        form_number: nil,
        form_name: "Main PSA",
        text: @text_content[main_start...main_end],
        start: main_start,
        end: main_end
      }
    end

    def identify_addenda
      addenda_markers = DETERMINISTIC_MARKERS[:addenda]
      form_patterns = {
        "22A" => DETERMINISTIC_MARKERS[:form_22a],
        "35" => DETERMINISTIC_MARKERS[:form_35],
        "22K" => DETERMINISTIC_MARKERS[:form_22k],
        "22VV" => DETERMINISTIC_MARKERS[:form_22vv],
        "22T" => DETERMINISTIC_MARKERS[:form_22t]
      }

      form_patterns.each do |form_num, patterns|
        form_start = find_first_marker(patterns)
        next unless form_start

        form_end = find_end_of_form(form_start, form_num)

        @segments << {
          type: :addenda,
          form_number: form_num,
          form_name: "Form #{form_num}",
          text: @text_content[form_start...form_end],
          start: form_start,
          end: form_end
        }
      end

      generic_addenda_start = find_first_marker([ /Addenda\s*:/i, /Addendum\s*:/i ])
      if generic_addenda_start
        generic_addenda_end = find_end_of_section(generic_addenda_start)

        existing_forms = @segments.select { |s| s[:type] == :addenda }.map { |s| s[:start] }
        if existing_forms.none? { |start| start >= generic_addenda_start && start < generic_addenda_end }
          @segments << {
            type: :addenda,
            form_number: nil,
            form_name: "Generic Addenda",
            text: @text_content[generic_addenda_start...generic_addenda_end],
            start: generic_addenda_start,
            end: generic_addenda_end
          }
        end
      end
    end

    def find_first_marker(patterns)
      positions = patterns.map do |pattern|
        match = @text_content.match(pattern)
        match ? match.begin(0) : nil
      end.compact

      positions.min
    end

    def find_end_of_section(start_position)
      next_form = @text_content[start_position..-1].match(/\n\s*Form\s+\d+[A-Z]*\b/i)
      if next_form
        start_position + next_form.begin(0)
      else
        authentic_sign = @text_content[start_position..-1].match(/\bAuthentisign\s+ID:/i)
        if authentic_sign
          start_position + authentic_sign.begin(0)
        else
          @text_content.length
        end
      end
    end

    def find_end_of_form(start_position, form_number)
      next_form_pattern = /\n\s*Form\s+\d+[A-Z]*\b/i
      next_form = @text_content[start_position + 100..-1].match(next_form_pattern)

      if next_form
        start_position + 100 + next_form.begin(0)
      else
        authentic_sign = @text_content[start_position..-1].match(/\bAuthentisign\s+ID:/i)
        if authentic_sign
          start_position + authentic_sign.begin(0)
        else
          find_end_of_section(start_position)
        end
      end
    end
  end
end
