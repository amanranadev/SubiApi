# frozen_string_literal: true

require "rails_helper"

RSpec.describe TransactionTmsSync, type: :model do
  describe "associations" do
    it { is_expected.to belong_to(:synced_transaction).class_name("Transaction") }
    it { is_expected.to belong_to(:rollout_credential) }
  end

  describe "validations" do
    subject { build(:transaction_tms_sync) }

    it { is_expected.to validate_presence_of(:status) }
    it { is_expected.to validate_inclusion_of(:status).in_array(TransactionTmsSync::STATUSES) }

    describe "uniqueness of transaction_id scoped to rollout_credential_id" do
      let(:credential) { create(:rollout_credential) }
      let(:transaction) { create(:transaction, user: credential.user) }

      before do
        create(:transaction_tms_sync, synced_transaction: transaction, rollout_credential: credential)
      end

      it "prevents duplicate transaction+credential combinations" do
        duplicate = build(:transaction_tms_sync, synced_transaction: transaction, rollout_credential: credential)
        expect(duplicate).not_to be_valid
        expect(duplicate.errors[:transaction_id]).to include("has already been taken")
      end

      it "allows same transaction with different credential" do
        other_credential = create(:rollout_credential, user: credential.user)
        sync = build(:transaction_tms_sync, synced_transaction: transaction, rollout_credential: other_credential)
        expect(sync).to be_valid
      end
    end
  end

  describe "#mark_synced!" do
    let(:sync_record) { create(:transaction_tms_sync) }

    it "updates status to synced with external_id" do
      sync_record.mark_synced!("ext_123")

      expect(sync_record.status).to eq(TransactionTmsSync::STATUS_SYNCED)
      expect(sync_record.external_id).to eq("ext_123")
      expect(sync_record.last_synced_at).to be_present
      expect(sync_record.error_count).to eq(0)
    end
  end

  describe "#mark_failed!" do
    let(:sync_record) { create(:transaction_tms_sync) }

    it "updates status to failed with error details" do
      sync_record.mark_failed!("Connection refused")

      expect(sync_record.status).to eq(TransactionTmsSync::STATUS_FAILED)
      expect(sync_record.last_error).to eq("Connection refused")
      expect(sync_record.error_count).to eq(1)
      expect(sync_record.last_error_at).to be_present
    end

    it "increments error_count on each failure" do
      2.times { sync_record.mark_failed!("Error") }
      expect(sync_record.error_count).to eq(2)
    end
  end

  describe "#should_retry?" do
    it "returns true when error_count is less than 5" do
      sync_record = build(:transaction_tms_sync, error_count: 4)
      expect(sync_record.should_retry?).to be true
    end

    it "returns false when error_count is 5 or more" do
      sync_record = build(:transaction_tms_sync, error_count: 5)
      expect(sync_record.should_retry?).to be false
    end
  end
end
