require "rails_helper"

RSpec.describe ChecklistTask, type: :model do
  describe "associations" do
    it { should belong_to(:checklist) }
    it { should have_many(:transaction_tasks) }
  end

  describe "validations" do
    it { should validate_presence_of(:name) }
  end

  describe "enums" do
    it { should define_enum_for(:priority).with_values(LOW: 0, MEDIUM: 1, HIGH: 2, URGENT: 3) }
  end

  describe "default scope" do
    let(:checklist) { create(:checklist) }
    let!(:task3) { create(:checklist_task, checklist: checklist, position: 3) }
    let!(:task1) { create(:checklist_task, checklist: checklist, position: 1) }
    let!(:task2) { create(:checklist_task, checklist: checklist, position: 2) }

    it "orders tasks by position" do
      expect(checklist.checklist_tasks.to_a).to eq([ task1, task2, task3 ])
    end
  end
end
