require "rails_helper"

RSpec.describe ChecklistApplicationService do
  let(:user) { create(:user) }
  let(:transaction) { create(:transaction, user: user, close_date: Date.current + 30.days) }
  let(:checklist) { create(:checklist, user: user) }
  let!(:checklist_task1) { create(:checklist_task, checklist: checklist, name: "Task 1", days_offset: -5, priority: :HIGH, position: 0) }
  let!(:checklist_task2) { create(:checklist_task, checklist: checklist, name: "Task 2", days_offset: 0, priority: :MEDIUM, position: 1) }
  let!(:checklist_task3) { create(:checklist_task, checklist: checklist, name: "Task 3", days_offset: 10, priority: :LOW, position: 2) }
  let(:base_date) { Date.current + 30.days }

  describe "#apply" do
    subject(:service) do
      described_class.new(
        transaction: transaction,
        checklist: checklist,
        base_date: base_date
      )
    end

    context "with valid inputs" do
      it "creates transaction tasks for each checklist task" do
        expect { service.apply }.to change { TransactionTask.count }.by(3)
      end

      it "returns true" do
        expect(service.apply).to be true
      end

      it "calculates due dates correctly" do
        service.apply
        tasks = transaction.transaction_tasks.reload

        expect(tasks.find_by(name: "Task 1").due_date.to_date).to eq(base_date - 5.days)
        expect(tasks.find_by(name: "Task 2").due_date.to_date).to eq(base_date)
        expect(tasks.find_by(name: "Task 3").due_date.to_date).to eq(base_date + 10.days)
      end

      it "sets priority from checklist task" do
        service.apply
        tasks = transaction.transaction_tasks.reload

        expect(tasks.find_by(name: "Task 1").priority).to eq("HIGH")
        expect(tasks.find_by(name: "Task 2").priority).to eq("MEDIUM")
        expect(tasks.find_by(name: "Task 3").priority).to eq("LOW")
      end

      it "links transaction tasks to checklist tasks" do
        service.apply
        tasks = transaction.transaction_tasks.reload

        expect(tasks.find_by(name: "Task 1").checklist_task).to eq(checklist_task1)
        expect(tasks.find_by(name: "Task 2").checklist_task).to eq(checklist_task2)
        expect(tasks.find_by(name: "Task 3").checklist_task).to eq(checklist_task3)
      end

      it "returns created tasks" do
        service.apply
        expect(service.created_tasks.count).to eq(3)
        expect(service.created_tasks.map(&:name)).to contain_exactly("Task 1", "Task 2", "Task 3")
      end
    end

    context "with string base_date" do
      subject(:service) do
        described_class.new(
          transaction: transaction,
          checklist: checklist,
          base_date: "2025-01-15"
        )
      end

      it "parses the date correctly" do
        service.apply
        task = transaction.transaction_tasks.find_by(name: "Task 2")
        expect(task.due_date.to_date).to eq(Date.parse("2025-01-15"))
      end
    end

    context "with nil transaction" do
      subject(:service) do
        described_class.new(
          transaction: nil,
          checklist: checklist,
          base_date: base_date
        )
      end

      it "returns false" do
        expect(service.apply).to be false
      end

      it "adds error message" do
        service.apply
        expect(service.errors).to include("Transaction is required")
      end
    end

    context "with nil checklist" do
      subject(:service) do
        described_class.new(
          transaction: transaction,
          checklist: nil,
          base_date: base_date
        )
      end

      it "returns false" do
        expect(service.apply).to be false
      end

      it "adds error message" do
        service.apply
        expect(service.errors).to include("Checklist is required")
      end
    end

    context "with nil base_date" do
      subject(:service) do
        described_class.new(
          transaction: transaction,
          checklist: checklist,
          base_date: nil
        )
      end

      it "returns false" do
        expect(service.apply).to be false
      end

      it "adds error message" do
        service.apply
        expect(service.errors).to include("Base date is required for calculating due dates")
      end
    end
  end
end
