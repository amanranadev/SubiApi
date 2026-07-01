require "rails_helper"

RSpec.describe Checklist, type: :model do
  describe "associations" do
    it { should belong_to(:user).optional }
    it { should belong_to(:team).optional }
    it { should have_many(:checklist_tasks).dependent(:destroy) }
  end

  describe "validations" do
    it { should validate_presence_of(:name) }
  end

  describe "scopes" do
    let(:user) { create(:user) }
    let(:other_user) { create(:user) }
    let(:team) { create(:team) }
    let!(:global_checklist) { create(:checklist, :global) }
    let!(:user_checklist) { create(:checklist, user: user) }
    let!(:team_checklist) { create(:checklist, team: team, user: nil) }
    let!(:other_user_checklist) { create(:checklist, user: other_user) }

    before do
      create(:team_user, user: user, team: team, role: :contributor)
    end

    describe ".global" do
      it "returns only global checklists" do
        expect(Checklist.global).to contain_exactly(global_checklist)
      end
    end

    describe ".for_user" do
      it "returns checklists for the specified user" do
        expect(Checklist.for_user(user)).to contain_exactly(user_checklist)
      end
    end

    describe ".for_team" do
      it "returns checklists for the specified team" do
        expect(Checklist.for_team(team)).to contain_exactly(team_checklist)
      end
    end

    describe ".accessible_by_user" do
      it "returns global, user-owned, and team checklists" do
        expect(Checklist.accessible_by_user(user)).to contain_exactly(
          global_checklist,
          user_checklist,
          team_checklist
        )
      end

      it "does not return other users' checklists" do
        expect(Checklist.accessible_by_user(user)).not_to include(other_user_checklist)
      end
    end
  end

  describe "nested attributes" do
    it "accepts nested attributes for checklist_tasks" do
      checklist = create(:checklist, checklist_tasks_attributes: [
        { name: "Task 1", days_offset: 5, priority: :HIGH },
        { name: "Task 2", days_offset: 10, priority: :MEDIUM }
      ])

      expect(checklist.checklist_tasks.count).to eq(2)
      expect(checklist.checklist_tasks.map(&:name)).to contain_exactly("Task 1", "Task 2")
    end
  end
end
