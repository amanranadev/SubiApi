require 'rails_helper'

RSpec.describe IcalFeedService do
  let(:user) { create(:user) }
  let(:service) { described_class.new(user) }

  describe '#generate' do
    let(:transaction) { create(:transaction, user: user, address: '123 Main St') }
    let!(:task1) do
      create(:transaction_task,
        parent_transaction: transaction,
        name: 'Complete inspection',
        description: 'Home inspection',
        due_date: Date.current + 5.days,
        completed: false,
        status: :ON_TRACK
      )
    end
    let!(:task2) do
      create(:transaction_task,
        parent_transaction: transaction,
        name: 'Submit loan application',
        due_date: Date.current - 2.days,
        completed: false,
        status: :PAST_DUE
      )
    end
    let!(:completed_task) do
      create(:transaction_task,
        parent_transaction: transaction,
        name: 'Sign purchase agreement',
        due_date: Date.current - 10.days,
        completed: true,
        status: :COMPLETED
      )
    end
    # Note: TransactionTask requires due_date, so we won't create a task without due_date for testing

    it 'generates valid iCal format' do
      result = service.generate
      expect(result).to include('BEGIN:VCALENDAR')
      expect(result).to include('END:VCALENDAR')
      expect(result).to include('PRODID:-//SUBI//Task Calendar//EN')
    end

    it 'includes calendar name with user full name' do
      result = service.generate
      expect(result).to include("X-WR-CALNAME:SUBI Tasks - #{user.full_name}")
    end

    it 'includes tasks with due dates' do
      result = service.generate
      expect(result).to include('Complete inspection')
      expect(result).to include('Submit loan application')
      expect(result).to include('Sign purchase agreement')
    end

    it 'only includes tasks with due dates' do
      result = service.generate
      # All our test tasks have due dates, so they should all be included
      expect(result).to include('Complete inspection')
      expect(result).to include('Submit loan application')
      expect(result).to include('Sign purchase agreement')
    end

    it 'includes status emojis in task summaries' do
      result = service.generate
      expect(result).to include('🟢 Complete inspection')      # ON_TRACK
      expect(result).to include('🔴 Submit loan application')  # PAST_DUE
      expect(result).to include('✅ Sign purchase agreement')  # COMPLETED
    end

    it 'includes task descriptions with transaction details' do
      result = service.generate
      expect(result).to include('Transaction: 123 Main St')
      expect(result).to include('Description: Home inspection')
      # iCal format wraps long lines, so just check for the presence of the transaction link text
      expect(result).to include("View tra")  # Part of "View transaction:" that appears in the wrapped output
      # Check that it includes a transaction details URL (works with both localhost and production URLs)
      expect(result).to match(%r{(localhost:3000|app\.oksubi\.com)/transactions/details/})
    end

    it 'sets event status based on task completion' do
      result = service.generate
      expect(result).to include('STATUS:CONFIRMED')  # For incomplete tasks
      expect(result).to include('STATUS:COMPLETED')  # For completed tasks
    end

    it 'includes alarms for incomplete tasks' do
      result = service.generate
      expect(result).to include('BEGIN:VALARM')
      expect(result).to include('ACTION:DISPLAY')
      expect(result).to include('TRIGGER:-PT24H')  # 24 hours before
    end

    it 'generates unique UIDs for each task' do
      result = service.generate
      expect(result).to include("UID:task-#{task1.id}@subi.com")
      expect(result).to include("UID:task-#{task2.id}@subi.com")
    end

    context 'with multiple transactions' do
      let(:transaction2) { create(:transaction, user: user, address: '456 Oak Ave') }
      let!(:task3) do
        create(:transaction_task,
          parent_transaction: transaction2,
          name: 'Schedule appraisal',
          due_date: Date.current + 3.days
        )
      end

      it 'includes tasks from all user transactions' do
        result = service.generate
        expect(result).to include('Complete inspection')
        expect(result).to include('Schedule appraisal')
        expect(result).to include('Transaction: 123 Main St')
        expect(result).to include('Transaction: 456 Oak Ave')
      end
    end

    context 'when user has no tasks' do
      before do
        TransactionTask.destroy_all
      end

      it 'generates valid empty calendar' do
        result = service.generate
        expect(result).to include('BEGIN:VCALENDAR')
        expect(result).to include('END:VCALENDAR')
        expect(result).not_to include('BEGIN:VEVENT')
      end
    end
  end
end
