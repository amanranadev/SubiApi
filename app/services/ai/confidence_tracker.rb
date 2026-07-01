module Ai
  class ConfidenceTracker
    def initialize
      @field_confidences = {}
      @conflicts = []
    end

    def set_confidence(field_path, value, confidence, source, evidence: nil)
      key = normalize_field_path(field_path)

      existing = @field_confidences[key]

      if existing.nil? || confidence > existing[:confidence]
        @field_confidences[key] = {
          value: value,
          confidence: confidence,
          source: source,
          evidence: evidence
        }
      elsif confidence == existing[:confidence] && value != existing[:value]
        record_conflict(key, existing, { value: value, confidence: confidence, source: source, evidence: evidence })
      end
    end

    def get_confidence(field_path)
      key = normalize_field_path(field_path)
      @field_confidences[key]
    end

    def record_conflict(field_path, candidate1, candidate2)
      @conflicts << {
        field: field_path,
        candidates: [
          {
            value: candidate1[:value],
            confidence: candidate1[:confidence],
            source: candidate1[:source],
            evidence: candidate1[:evidence]
          },
          {
            value: candidate2[:value],
            confidence: candidate2[:confidence],
            source: candidate2[:source],
            evidence: candidate2[:evidence]
          }
        ],
        resolution: choose_resolution(candidate1, candidate2)
      }
    end

    def conflicts
      @conflicts
    end

    def all_confidences
      @field_confidences
    end

    def audit_trail(field_path)
      key = normalize_field_path(field_path)
      conf = @field_confidences[key]
      return nil unless conf

      {
        field: field_path,
        value: conf[:value],
        confidence: conf[:confidence],
        source: conf[:source],
        evidence: conf[:evidence],
        conflicts: @conflicts.select { |c| c[:field] == key }
      }
    end

    private

    def normalize_field_path(path)
      path.to_s.downcase.gsub(/[^a-z0-9_]/, "_")
    end

    def choose_resolution(candidate1, candidate2)
      if candidate1[:confidence] > candidate2[:confidence]
        candidate1
      elsif candidate2[:confidence] > candidate1[:confidence]
        candidate2
      elsif candidate1[:source] == "explicit_date" && candidate2[:source] != "explicit_date"
        candidate1
      elsif candidate2[:source] == "explicit_date" && candidate1[:source] != "explicit_date"
        candidate2
      else
        candidate1
      end
    end
  end
end
