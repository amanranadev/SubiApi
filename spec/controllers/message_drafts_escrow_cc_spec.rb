require "rails_helper"

RSpec.describe MessageDraftsController, type: :controller do
  let(:user) { create(:user) }
  let(:transaction) do
    create(:transaction,
      user: user,
      agent_email: "agent@example.com",
      broker_mint_email: "broker@example.com",
      buyers_and_sellers: {
        "buyers" => [
          { "firstName" => "Alice", "lastName" => "Smith", "email" => "alice@example.com" },
          { "firstName" => "Bob",   "lastName" => "Jones", "email" => "bob@example.com" }
        ],
        "sellers" => [
          { "firstName" => "Carol", "lastName" => "White", "email" => "carol@example.com" }
        ]
      }.to_json
    )
  end

  subject(:controller_instance) do
    described_class.new.tap do |c|
      c.instance_variable_set(:@_request, ActionDispatch::TestRequest.create)
    end
  end

  describe "#collect_escrow_cc_emails" do
    let(:escrow_email) { "escrow@example.com" }

    it "includes buyer emails in CC" do
      result = controller_instance.send(:collect_escrow_cc_emails, transaction)
      expect(result).to include("alice@example.com", "bob@example.com")
    end

    it "includes seller emails in CC" do
      result = controller_instance.send(:collect_escrow_cc_emails, transaction)
      expect(result).to include("carol@example.com")
    end

    it "includes the transaction owner (TC) email in CC" do
      result = controller_instance.send(:collect_escrow_cc_emails, transaction)
      expect(result).to include(user.email)
    end

    it "includes agent and broker emails in CC" do
      result = controller_instance.send(:collect_escrow_cc_emails, transaction)
      expect(result).to include("agent@example.com", "broker@example.com")
    end

    it "excludes the escrow officer (to: address) from CC when exclude_email is given" do
      result = controller_instance.send(:collect_escrow_cc_emails, transaction, exclude_email: escrow_email)
      expect(result).not_to include(escrow_email)
    end

    it "excludes case-insensitively" do
      result = controller_instance.send(:collect_escrow_cc_emails, transaction, exclude_email: "ALICE@EXAMPLE.COM")
      expect(result).not_to include("alice@example.com")
    end

    it "returns no duplicates" do
      result = controller_instance.send(:collect_escrow_cc_emails, transaction)
      expect(result).to eq(result.uniq)
    end

    it "returns all CC recipients when exclude_email is nil" do
      result = controller_instance.send(:collect_escrow_cc_emails, transaction, exclude_email: nil)
      expect(result).to include("alice@example.com", "bob@example.com", "carol@example.com")
    end

    context "when a buyer has no email" do
      let(:transaction) do
        create(:transaction,
          user: user,
          buyers_and_sellers: {
            "buyers" => [
              { "firstName" => "No", "lastName" => "Email" }
            ],
            "sellers" => []
          }.to_json
        )
      end

      it "skips buyers without email without raising" do
        expect { controller_instance.send(:collect_escrow_cc_emails, transaction) }.not_to raise_error
      end

      it "does not add nil to the list" do
        result = controller_instance.send(:collect_escrow_cc_emails, transaction)
        expect(result).not_to include(nil)
      end
    end
  end
end
