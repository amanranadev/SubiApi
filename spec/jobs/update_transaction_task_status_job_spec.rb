require 'rails_helper'

RSpec.describe UpdateTransactionTaskStatusJob, type: :job do
  describe '#perform' do
    let(:user) { create(:user) }
    let(:transaction) { create(:transaction, user: user, deleted: false, is_active: true) }

    it 'runs without SQL errors' do
      create(:transaction_task,
        parent_transaction: transaction,
        due_date: Date.yesterday,
        completed: false,
        status: :ON_TRACK
      )

      expect { described_class.new.perform }.not_to raise_error
    end
  end
end
