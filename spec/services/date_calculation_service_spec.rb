require 'rails_helper'

RSpec.describe DateCalculationService do
  describe '.parse_date' do
    it 'parses m/d/yyyy as US month/day' do
      expect(DateCalculationService.parse_date("11/5/2025")).to eq(Date.new(2025, 11, 5))
      expect(DateCalculationService.parse_date("5/11/2025")).to eq(Date.new(2025, 5, 11))
      expect(DateCalculationService.parse_date("1/1/2025")).to eq(Date.new(2025, 1, 1))
      expect(DateCalculationService.parse_date("12/31/2025")).to eq(Date.new(2025, 12, 31))
    end

    it 'parses m-d-yyyy as US month/day' do
      expect(DateCalculationService.parse_date("11-5-2025")).to eq(Date.new(2025, 11, 5))
      expect(DateCalculationService.parse_date("5-11-2025")).to eq(Date.new(2025, 5, 11))
    end

    it 'parses mm/dd/yyyy as US month/day' do
      expect(DateCalculationService.parse_date("11/05/2025")).to eq(Date.new(2025, 11, 5))
      expect(DateCalculationService.parse_date("05/11/2025")).to eq(Date.new(2025, 5, 11))
    end

    it 'parses mm-dd-yyyy as US month/day' do
      expect(DateCalculationService.parse_date("11-05-2025")).to eq(Date.new(2025, 11, 5))
      expect(DateCalculationService.parse_date("05-11-2025")).to eq(Date.new(2025, 5, 11))
    end

    it 'handles 2-digit years' do
      expect(DateCalculationService.parse_date("11/5/25")).to eq(Date.new(2025, 11, 5))
      expect(DateCalculationService.parse_date("5/11/25")).to eq(Date.new(2025, 5, 11))
    end

    it 'handles Date objects' do
      date = Date.new(2025, 11, 5)
      expect(DateCalculationService.parse_date(date)).to eq(date)
    end

    it 'returns nil for invalid dates' do
      expect(DateCalculationService.parse_date(nil)).to be_nil
      expect(DateCalculationService.parse_date("")).to be_nil
      expect(DateCalculationService.parse_date("invalid")).to be_nil
    end

    it 'cleans spaces from date strings' do
      expect(DateCalculationService.parse_date("11/5/202 5")).to eq(Date.new(2025, 11, 5))
      expect(DateCalculationService.parse_date("11 / 5 / 2025")).to eq(Date.new(2025, 11, 5))
    end
  end
end
