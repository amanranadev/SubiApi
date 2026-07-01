# frozen_string_literal: true

require "rails_helper"

RSpec.describe CadetFillService do
  let(:user) { create(:user) }
  let(:service) { described_class.new(user) }

  describe "#resolve_command" do
    let!(:transaction) do
      create(
        :transaction,
        user: user,
        address: "123 Downtown St",
        cadet_command: "Dotloop Downtown St",
        is_active: true,
        deleted: false
      )
    end

    it "matches exact cadet command case-insensitively" do
      expect(service.resolve_command("Dotloop downtown st")).to eq(transaction)
    end

    it "matches shorthand target against stored command tail" do
      expect(service.resolve_command("Dotloop Downtown")).to eq(transaction)
    end

    it "matches address-derived property name" do
      expect(service.resolve_command("Dotloop Downtown St")).to eq(transaction)
    end

    it "still resolves legacy pinpoint phrases against stored Dotloop commands" do
      expect(service.resolve_command("pinpoint downtown st")).to eq(transaction)
    end

    context "with legacy stored pinpoint command" do
      let!(:transaction) do
        create(
          :transaction,
          user: user,
          address: "345 Diagon Alley",
          cadet_command: "pinpoint Diagon Alley",
          is_active: true,
          deleted: false
        )
      end

      it "matches Dotloop phrase against legacy stored command" do
        expect(service.resolve_command("Dotloop diagon alley")).to eq(transaction)
      end

      it "returns Dotloop command in resolve payload" do
        payload = service.resolve_payload(transaction)
        expect(payload[:cadet_command]).to eq("Dotloop Diagon Alley")
      end
    end

    context "with legacy stored pinpoint command (downtown)" do
      let!(:transaction) do
        create(
          :transaction,
          user: user,
          address: "123 Downtown St",
          cadet_command: "pinpoint Downtown St",
          is_active: true,
          deleted: false
        )
      end

      it "matches Dotloop phrase against legacy stored command" do
        expect(service.resolve_command("Dotloop downtown st")).to eq(transaction)
      end
    end
  end

  describe "#request_fill" do
    let!(:transaction) do
      create(
        :transaction,
        user: user,
        address: "123 Downtown St",
        cadet_command: "Dotloop Downtown St",
        is_active: true,
        deleted: false
      )
    end
    let!(:user_chat) { create(:user_chat, user: user) }

    it "broadcasts cadet_fill_requested with stored command" do
      expect(ChatChannel).to receive(:broadcast_to).with(
        user,
        hash_including(
          type: "cadet_fill_requested",
          transaction_id: transaction.id.to_s,
          cadet_command: "Dotloop Downtown St"
        )
      )

      result = service.request_fill(user_chat: user_chat, transaction: transaction)
      expect(result[:success]).to be(true)
    end
  end
end
