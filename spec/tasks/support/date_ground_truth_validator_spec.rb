require 'rails_helper'
require_relative '../../../lib/tasks/support/date_ground_truth_validator'

RSpec.describe Tasks::Support::DateGroundTruthValidator do
  let(:validator) { described_class.new }

  let(:ground_truth_entries) do
    [
      {
        contingency: "Earnest Money Deposit",
        form_reference: "Form 21",
        timeframe_days: 3,
        start_trigger: "Mutual Acceptance",
        calculated_deadline: Date.new(2025, 4, 11),
        notes: "Buyer to deliver EMD to escrow",
        is_child_task: false
      },
      {
        contingency: "Title Review",
        form_reference: "Form 22T",
        timeframe_days: 5,
        start_trigger: "Receipt of Preliminary Title",
        calculated_deadline: Date.new(2025, 4, 20),
        notes: "Buyer review of title commitment",
        is_child_task: false
      }
    ]
  end

  let(:analysis_result) do
    {
      "forms" => [
        {
          "form_code" => "21",
          "name" => "Form 21",
          "tasks" => [
            {
              "taskName" => "Earnest Money Deposit",
              "deadline_key" => "earnest_money_delivery",
              "dueDate" => {
                "normalized" => "04-11-2025"
              }
            }
          ]
        },
        {
          "form_code" => "22T",
          "name" => "Form 22T",
          "tasks" => [
            {
              "taskName" => "Title Review",
              "deadline_key" => "title_buyer_review",
              "dueDate" => {
                "normalized" => "04-20-2025"
              }
            }
          ]
        }
      ]
    }
  end

  describe '#validate_analysis_against_ground_truth' do
    it 'validates extracted dates against ground truth' do
      result = validator.validate_analysis_against_ground_truth(analysis_result, ground_truth_entries)

      expect(result[:validation_results].length).to eq(2)
      expect(result[:metrics][:matches_count]).to eq(2)
      expect(result[:metrics][:mismatches_count]).to eq(0)
    end

    it 'identifies mismatches' do
      analysis_result["forms"][0]["tasks"][0]["dueDate"]["normalized"] = "04-12-2025"
      result = validator.validate_analysis_against_ground_truth(analysis_result, ground_truth_entries)

      expect(result[:metrics][:matches_count]).to eq(1)
      expect(result[:metrics][:mismatches_count]).to eq(1)
    end

    it 'identifies missing tasks' do
      analysis_result["forms"] = []
      result = validator.validate_analysis_against_ground_truth(analysis_result, ground_truth_entries)

      expect(result[:metrics][:missing_tasks_count]).to eq(2)
    end

    it 'calculates accuracy metrics' do
      result = validator.validate_analysis_against_ground_truth(analysis_result, ground_truth_entries)

      expect(result[:metrics][:accuracy_rate]).to eq(100.0)
      expect(result[:metrics][:total_validated]).to eq(2)
    end

    it 'handles empty ground truth' do
      result = validator.validate_analysis_against_ground_truth(analysis_result, [])

      expect(result[:validation_results]).to eq([])
      expect(result[:metrics][:accuracy_rate]).to eq(0.0)
    end

    it 'handles tasks without dates' do
      analysis_result["forms"][0]["tasks"][0]["dueDate"] = nil
      result = validator.validate_analysis_against_ground_truth(analysis_result, ground_truth_entries)

      expect(result[:validation_results].any? { |r| r[:status] == "missing" }).to be true
    end
  end

  describe '#compare_dates' do
    it 'identifies exact matches' do
      result = validator.send(:compare_dates, Date.new(2025, 4, 11), Date.new(2025, 4, 11))
      expect(result[:status]).to eq("match")
      expect(result[:category]).to eq("exact_match")
    end

    it 'identifies mismatches' do
      result = validator.send(:compare_dates, Date.new(2025, 4, 11), Date.new(2025, 4, 12))
      expect(result[:status]).to eq("mismatch")
      expect(result[:category]).to eq("off_by_1_day")
      expect(result[:difference_days]).to eq(1)
    end

    it 'handles missing dates' do
      result = validator.send(:compare_dates, nil, Date.new(2025, 4, 11))
      expect(result[:status]).to eq("missing")
      expect(result[:category]).to eq("missing_extracted_date")
    end
  end
end
