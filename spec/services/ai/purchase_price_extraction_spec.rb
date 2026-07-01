require "rails_helper"

RSpec.describe "Purchase Price Extraction", :validation do
  describe "does not treat street number as purchase price" do
    it "extracts 315,000 instead of 11397 from test 4" do
      test_file_path = Rails.root.join("ai-files", "test 4.txt")
      skip "Test file not found: #{test_file_path}" unless File.exist?(test_file_path)

      text_content = File.read(test_file_path)
      # Extract the actual text content from the JSON structure
      if text_content.start_with?("{")
        json_data = JSON.parse(text_content)
        text_content = json_data.dig("content", json_data["rawFile"]) || text_content
      end

      # Initialize the extractor
      evidence_index = Ai::DocumentEvidenceIndex.new(text_content).build_index
      extractor = Ai::HeaderFactsExtractor.new(evidence_index)

      # Extract purchase price
      facts = extractor.extract_purchase_price(text_content)

      if facts && facts.any?
        amount_fact = facts.find { |f| f[:field_key] == :amount || f[:field_key] == :purchase_price }
        extracted_price = amount_fact[:value] if amount_fact

        expect(extracted_price).to eq(315_000),
          "Expected purchase price 315,000 but got #{extracted_price}. " \
          "This test ensures street numbers like 11397 are not mistaken for purchase prices."
      else
        fail "No purchase price facts extracted. Expected 315,000."
      end
    end

    it "rejects 4-5 digit numbers without currency formatting" do
      text = "Purchase Price: 11397 Dodson Rd NW"
      val = Ai::MoneyParsing.parse_currency_candidate(text)
      expect(val).to be_nil, "Should reject 11397 as it has no $ or comma"
    end

    it "accepts properly formatted currency" do
      text = "Purchase Price: $315,000.00"
      val = Ai::MoneyParsing.parse_currency_candidate(text)
      expect(val).to eq(315_000)
    end

    it "accepts currency with commas" do
      text = "Purchase Price: 315,000"
      val = Ai::MoneyParsing.parse_currency_candidate(text)
      expect(val).to eq(315_000)
    end

    it "accepts 6+ digit numbers even without formatting" do
      text = "Purchase Price: 315000"
      val = Ai::MoneyParsing.parse_currency_candidate(text)
      expect(val).to eq(315_000)
    end

    it "detects street context" do
      expect(Ai::MoneyParsing.street_context?("11397 Dodson Rd NW")).to be true
      expect(Ai::MoneyParsing.street_context?("Purchase Price: 315,000")).to be false
    end

    it "detects money-like formatting" do
      expect(Ai::MoneyParsing.money_like?("$315,000")).to be true
      expect(Ai::MoneyParsing.money_like?("315,000")).to be true
      expect(Ai::MoneyParsing.money_like?("11397")).to be false
    end
  end
end
