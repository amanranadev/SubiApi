require 'rails_helper'

RSpec.describe Transaction, type: :model do
  describe 'associations' do
    it { should belong_to(:user) }
    it { should belong_to(:team).optional }
    it { should have_many(:transaction_tasks).dependent(:destroy) }
    it { should have_many(:user_uploads).with_foreign_key('related_transaction_id').dependent(:nullify) }
    it { should have_many(:transaction_tms_syncs).dependent(:destroy) }
    it { should have_and_belong_to_many(:selected_tasks).class_name('Task').join_table('tasks_transactions') }
  end

  describe 'validations' do
    it { should validate_presence_of(:amount) }
    it { should validate_presence_of(:description) }
    it { should validate_presence_of(:date) }
    it { should validate_presence_of(:address) }
    it { should validate_presence_of(:transaction_category) }
    it { should validate_presence_of(:user_id) }
  end

  describe 'enums' do
    it { should define_enum_for(:transaction_category).with_values(PSA: 0, LISTING: 1) }
    it { should define_enum_for(:psa_type).with_values(RESIDENTIAL: 0, VACANT_LAND: 1, MANUFACTURED_HOME_LEASED_LAND: 2, CONDOMINIUM: 3, MULTIFAMILY: 4, COMMERCIAL: 5).with_prefix }
    it { should define_enum_for(:listing_type).with_values(RESIDENTIAL: 0, VACANT_LAND: 1, MANUFACTURED_HOME_LEASED_LAND: 2, CONDOMINIUM: 3, MULTIFAMILY: 4, COMMERCIAL: 5).with_prefix }
  end

  describe 'scopes' do
    let!(:active_transaction) { create(:transaction, is_active: true, deleted: false) }
    let!(:archived_transaction) { create(:transaction, is_active: false, deleted: false) }
    let!(:deleted_transaction) { create(:transaction, deleted: true) }

    it 'returns active transactions' do
      expect(Transaction.active).to include(active_transaction)
      expect(Transaction.active).not_to include(archived_transaction)
      expect(Transaction.active).not_to include(deleted_transaction)
    end

    it 'returns archived transactions' do
      expect(Transaction.archived).to include(archived_transaction)
      expect(Transaction.archived).not_to include(active_transaction)
      expect(Transaction.archived).not_to include(deleted_transaction)
    end

    it 'returns deleted transactions' do
      expect(Transaction.deleted).to include(deleted_transaction)
      expect(Transaction.deleted).not_to include(active_transaction)
      expect(Transaction.deleted).not_to include(archived_transaction)
    end
  end

  describe 'instance methods' do
    let(:transaction) { create(:transaction, is_active: true) }

    describe '#archive!' do
      it 'archives the transaction' do
        expect {
          transaction.archive!
        }.to change { transaction.is_active }.from(true).to(false)
          .and change { transaction.archived_at }.from(nil)
      end
    end

    describe '#unarchive!' do
      let(:transaction) { create(:transaction, is_active: false, archived_at: Time.current) }

      it 'unarchives the transaction' do
        expect {
          transaction.unarchive!
        }.to change { transaction.is_active }.from(false).to(true)
          .and change { transaction.archived_at }.to(nil)
      end
    end

    describe '#soft_delete!' do
      it 'soft deletes the transaction' do
        expect {
          transaction.soft_delete!
        }.to change { transaction.deleted }.from(false).to(true)
          .and change { transaction.deleted_at }.from(nil)
      end
    end
  end

  describe 'factory' do
    it 'has a valid factory' do
      user = create(:user)
      expect(build(:transaction, user: user)).to be_valid
    end
  end

  describe 'TMS sync behavior' do
    describe '#set_tms_sync_enabled' do
      context 'when user has TMS integration connected' do
        let(:user) { create(:user) }

        before do
          create(:rollout_credential, user: user)
        end

        it 'sets tms_sync_enabled to true' do
          transaction = create(:transaction, user: user)
          expect(transaction.tms_sync_enabled).to be true
        end

        it 'queues TMS sync job on create' do
          expect {
            create(:transaction, user: user)
          }.to have_enqueued_job(RolloutTmsSyncJob)
        end
      end

      context 'when user does NOT have TMS integration connected' do
        let(:user) { create(:user) }

        it 'sets tms_sync_enabled to false' do
          transaction = create(:transaction, user: user)
          expect(transaction.tms_sync_enabled).to be false
        end

        it 'does NOT queue TMS sync job on create' do
          expect {
            create(:transaction, user: user)
          }.not_to have_enqueued_job(RolloutTmsSyncJob)
        end
      end
    end

    describe 'backfill prevention' do
      let(:user) { create(:user) }

      it 'does NOT sync old transactions when TMS is connected later' do
        # Create transaction BEFORE user connects TMS
        transaction = create(:transaction, user: user)
        expect(transaction.tms_sync_enabled).to be false

        # User connects TMS later
        create(:rollout_credential, user: user)
        user.reload

        # Update the transaction
        expect {
          transaction.update!(description: "Updated description")
        }.not_to have_enqueued_job(RolloutTmsSyncJob)
      end

      it 'DOES sync transactions created AFTER TMS is connected' do
        # User connects TMS first
        create(:rollout_credential, user: user)

        # Create transaction AFTER TMS is connected
        transaction = nil
        expect {
          transaction = create(:transaction, user: user)
        }.to have_enqueued_job(RolloutTmsSyncJob)

        expect(transaction.tms_sync_enabled).to be true

        # Updates should also queue sync
        expect {
          transaction.update!(description: "Updated description")
        }.to have_enqueued_job(RolloutTmsSyncJob)
      end
    end

    describe '#has_tms_integration?' do
      let(:user) { create(:user) }
      let(:transaction) { create(:transaction, user: user) }

      it 'returns false when user has no TMS credentials' do
        expect(transaction.has_tms_integration?).to be false
      end

      it 'returns true when user has TMS credentials' do
        create(:rollout_credential, user: user)
        expect(transaction.has_tms_integration?).to be true
      end
    end
  end
end
