require 'rails_helper'

RSpec.describe ConnectedAccountCalendarEvent, type: :model do
  describe 'associations' do
    it { should belong_to(:transaction_task) }
    it { should belong_to(:connected_account) }
  end

  describe 'validations' do
    it { should validate_presence_of(:external_event_id) }
    it { should validate_presence_of(:external_calendar_id) }

    describe 'uniqueness validation' do
      subject { create(:connected_account_calendar_event) }
      it { should validate_uniqueness_of(:connected_account_id).scoped_to(:transaction_task_id).ignoring_case_sensitivity }
    end
  end

  describe 'factory' do
    it 'has a valid factory' do
      expect(build(:connected_account_calendar_event)).to be_valid
    end
  end
end
