require 'rails_helper'
require_relative '../../../lib/tasks/support/ground_truth_csv_parser'

RSpec.describe Tasks::Support::GroundTruthCsvParser do
  let(:parser) { described_class.new }
  let(:sample_csv_content) do
    <<~CSV
      Contingency,Form Reference,Timeframe (Days),Start Trigger,Calculated Deadline,Notes
      Earnest Money Deposit,Form 21 Earnest Money,3 days,Mutual Acceptance,4/11/2025,Buyer to deliver EMD to escrow
      Information Verification ,Form 21 ,5 Days,Mutual Acceptance,4/15/2025,
      Financing Contingency,Form 22A 1,5days,Mutual Acceptance,4/15/2025,Buyer Loan approval
      Title Review,Form 22T,5 days,Receipt of Preliminary Title,,Buyer review of title commitment
      Inspection Period,Form 35,10 days,Mutual Acceptance,4/18/2025,Includes inspection & repair request
      Inspection Response- Child,Form 35R,3 days,Receipt of Inspection Response,,Buyer response window
    CSV
  end

  let(:temp_csv_file) do
    file = Tempfile.new([ 'test', '.csv' ])
    file.write(sample_csv_content)
    file.rewind
    file
  end

  after do
    temp_csv_file.close
    temp_csv_file.unlink
  end

  describe '#parse_csv' do
    it 'parses CSV file and returns structured entries' do
      entries = parser.parse_csv(temp_csv_file.path)

      expect(entries.length).to eq(6)
      expect(entries.first).to include(
        contingency: "Earnest Money Deposit",
        form_reference: "Form 21 Earnest Money",
        timeframe_days: 3,
        start_trigger: "Mutual Acceptance",
        notes: "Buyer to deliver EMD to escrow",
        is_child_task: false
      )
      expect(entries.first[:calculated_deadline]).to eq(Date.new(2025, 4, 11))
    end

    it 'detects child tasks' do
      entries = parser.parse_csv(temp_csv_file.path)
      child_task = entries.find { |e| e[:contingency].include?("Child") }

      expect(child_task).to be_present
      expect(child_task[:is_child_task]).to be true
    end

    it 'handles empty calculated deadline' do
      entries = parser.parse_csv(temp_csv_file.path)
      title_review = entries.find { |e| e[:contingency] == "Title Review" }

      expect(title_review[:calculated_deadline]).to be_nil
    end

    it 'handles missing CSV file' do
      entries = parser.parse_csv("/nonexistent/file.csv")
      expect(entries).to eq([])
    end
  end

  describe '#pair_csv_with_pdf' do
    let(:csv_files) do
      [
        "/path/to/Contingency_Timeline(121 5th St Alley).csv",
        "/path/to/Contingency_Timeline(2442 Canyon Hills Dr).csv"
      ]
    end

    it 'matches CSV to PDF by address' do
      pdf_path = "/path/to/121 5th St Alley, Mutual Acceptance.pdf"
      matched = parser.pair_csv_with_pdf(pdf_path, csv_files)

      expect(matched).to eq("/path/to/Contingency_Timeline(121 5th St Alley).csv")
    end

    it 'handles variations in address format' do
      pdf_path = "/path/to/2442 Canyon Hills Dr - Counter (1).pdf"
      matched = parser.pair_csv_with_pdf(pdf_path, csv_files)

      expect(matched).to eq("/path/to/Contingency_Timeline(2442 Canyon Hills Dr).csv")
    end

    it 'returns nil if no match found' do
      pdf_path = "/path/to/Unknown Address.pdf"
      matched = parser.pair_csv_with_pdf(pdf_path, csv_files)

      expect(matched).to be_nil
    end
  end

  describe '#load_csv_files' do
    let(:temp_dir) { Dir.mktmpdir }
    let(:csv_file1) { File.join(temp_dir, "Contingency_Timeline(Test 1).csv") }
    let(:csv_file2) { File.join(temp_dir, "Contingency_Timeline(Test 2).csv") }
    let(:other_file) { File.join(temp_dir, "other.csv") }

    before do
      File.write(csv_file1, "test")
      File.write(csv_file2, "test")
      File.write(other_file, "test")
    end

    after do
      FileUtils.rm_rf(temp_dir)
    end

    it 'finds all CSV files matching pattern' do
      files = parser.load_csv_files(temp_dir)

      expect(files).to include(csv_file1, csv_file2)
      expect(files).not_to include(other_file)
    end
  end
end
