require "rails_helper"

RSpec.describe AiContactMatchingJob, type: :job do
  let(:user) { create(:user) }
  let(:connected_account) { create(:connected_account, user: user, provider: "google_oauth2") }
  let(:job) { described_class.new }

  before do
    # Mock the services
    allow(ContactImportService).to receive(:new).and_return(double)
    ai_service_mock = double
    allow(ai_service_mock).to receive(:categorize_contact).and_return({
      "category" => "LENDER",
      "confidence" => 0.9,
      "reasoning" => "Company name indicates banking/lending",
      "is_real_estate_professional" => true
    })
    allow(Ai::ContactCategorizationService).to receive(:new).and_return(ai_service_mock)
    allow(JobNotificationService).to receive(:broadcast_job_started)
    allow(JobNotificationService).to receive(:broadcast_job_completed)
    allow(JobNotificationService).to receive(:broadcast_job_failed)
    allow(JobNotificationService).to receive(:broadcast_streaming_update)
  end

  describe "#perform" do
    context "with valid user and connected account" do
      it "processes contacts and finds matches" do
        # Mock the contact service
        contact_service = double
        allow(ContactImportService).to receive(:new).with(user, connected_account).and_return(contact_service)

        # Mock gathering contacts
        allow(job).to receive(:gather_all_contacts).and_return([
          {
            external_id: "test_1",
            external_provider: "gmail",
            individual_name: "John Smith",
            company_name: "First National Bank",
            email: "john@fnb.com",
            phone_number: "(555) 123-4567",
            website: "https://fnb.com",
            source: "saved_contact"
          }
        ])

        # Mock email content fetching
        allow(job).to receive(:fetch_email_contents).and_return({
          "john@fnb.com" => "This is a mortgage application email..."
        })

        # AI categorization is now handled by the mocked AI service

        # Mock finding best matches
        allow(job).to receive(:find_best_matches).and_return({
          "lender" => {
            contact: {
              external_id: "test_1",
              external_provider: "gmail",
              individual_name: "John Smith",
              company_name: "First National Bank",
              email: "john@fnb.com",
              phone_number: "(555) 123-4567",
              website: "https://fnb.com",
              source: "saved_contact"
            },
            confidence: 0.9,
            reasoning: "Company name indicates banking/lending"
          }
        })

        # Mock saving contacts
        allow(job).to receive(:save_contact_matches)

        # Perform the job
        job.perform(user.id, connected_account.id)

        # Verify job notifications were sent
        expect(JobNotificationService).to have_received(:broadcast_job_started)
        expect(JobNotificationService).to have_received(:broadcast_job_completed)
      end
    end

    context "when user is not found" do
      it "returns early without processing" do
        job.perform(999999, connected_account.id)

        expect(JobNotificationService).not_to have_received(:broadcast_job_started)
      end
    end

    context "when connected account is not found" do
      it "returns early without processing" do
        job.perform(user.id, 999999)

        expect(JobNotificationService).not_to have_received(:broadcast_job_started)
      end
    end

    context "when an error occurs" do
      it "broadcasts job failure" do
        allow(job).to receive(:gather_all_contacts).and_raise(StandardError.new("Test error"))

        expect { job.perform(user.id, connected_account.id) }.to raise_error(StandardError)

        expect(JobNotificationService).to have_received(:broadcast_job_started)
        expect(JobNotificationService).to have_received(:broadcast_job_failed)
      end
    end
  end

  describe "private methods" do
    let(:contact_service) { double }
    let(:ai_service) { double }

    before do
      allow(ContactImportService).to receive(:new).and_return(contact_service)
      allow(Ai::ContactCategorizationService).to receive(:new).and_return(ai_service)
    end

    describe "#find_best_matches" do
      it "finds the best match for each category" do
        categorized_contacts = {
          "LENDER" => [
            {
              contact: { email: "lender1@bank.com" },
              categorization: { "confidence" => 0.7, "reasoning" => "Good match" }
            },
            {
              contact: { email: "lender2@bank.com" },
              categorization: { "confidence" => 0.9, "reasoning" => "Better match" }
            }
          ],
          "TITLE_COMPANY" => [
            {
              contact: { email: "title@company.com" },
              categorization: { "confidence" => 0.8, "reasoning" => "Title company" }
            }
          ]
        }

        result = job.send(:find_best_matches, categorized_contacts)

        expect(result.keys).to include("lender", "title_company")
        expect(result["lender"][:confidence]).to eq(0.9)
        expect(result["title_company"][:confidence]).to eq(0.8)
      end

      it "filters out low confidence matches" do
        categorized_contacts = {
          "LENDER" => [
            {
              contact: { email: "lender@bank.com" },
              categorization: { "confidence" => 0.5, "reasoning" => "Low confidence" }
            }
          ]
        }

        result = job.send(:find_best_matches, categorized_contacts)

        expect(result).to be_empty
      end
    end
  end
end
