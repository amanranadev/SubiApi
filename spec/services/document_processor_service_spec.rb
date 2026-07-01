# frozen_string_literal: true

require "rails_helper"

RSpec.describe DocumentProcessorService do
  let(:process_url) { "#{DocumentProcessorService::API_BASE_URL}/process" }
  let(:tempfile) { Tempfile.new([ "doc", ".pdf" ]).tap { |f| f.write("pdf content"); f.rewind } }

  before do
    allow(Rails.logger).to receive(:info)
    allow(Rails.logger).to receive(:warn)
    allow(Rails.logger).to receive(:error)
  end

  after { tempfile.close; tempfile.unlink }

  describe "#process" do
    context "when the API returns success" do
      before do
        stub_request(:post, process_url)
          .to_return(status: 200, body: { "transaction_data" => "ok" }.to_json, headers: { "Content-Type" => "application/json" })
      end

      it "returns parsed JSON and does not retry" do
        service = described_class.new
        result = service.process(tempfile, {})

        expect(result).to eq("transaction_data" => "ok")
        expect(WebMock).to have_requested(:post, process_url).once
      end
    end

    context "when connection fails (no HTTP retries; raises ProcessingError)" do
      before do
        stub_request(:post, process_url)
          .to_raise(Faraday::ConnectionFailed.new("Connection refused"))
      end

      it "raises ProcessingError after one attempt (job layer will retry up to 3 times)" do
        service = described_class.new

        expect { service.process(tempfile, {}) }.to raise_error(
          described_class::ProcessingError,
          /Failed to connect to document processor API/
        )
        expect(WebMock).to have_requested(:post, process_url).once
      end
    end

    context "when the API returns 400" do
      before do
        stub_request(:post, process_url)
          .to_return(status: 400, body: { "error" => "Invalid document" }.to_json, headers: { "Content-Type" => "application/json" })
      end

      it "raises PermanentError and does not retry" do
        service = described_class.new

        expect { service.process(tempfile, {}) }.to raise_error(
          described_class::PermanentError,
          /Bad request/
        )
        expect(WebMock).to have_requested(:post, process_url).once
      end
    end

    context "when the API returns 422" do
      before do
        stub_request(:post, process_url)
          .to_return(status: 422, body: { "message" => "Unprocessable" }.to_json, headers: { "Content-Type" => "application/json" })
      end

      it "raises PermanentError and does not retry" do
        service = described_class.new

        expect { service.process(tempfile, {}) }.to raise_error(
          described_class::PermanentError,
          /Unprocessable document/
        )
        expect(WebMock).to have_requested(:post, process_url).once
      end
    end

    context "when the API returns 503 (transient; no HTTP retries, job will retry)" do
      before do
        stub_request(:post, process_url).to_return(status: 503, body: "Service Unavailable")
      end

      it "raises ProcessingError so the job can retry" do
        service = described_class.new

        expect { service.process(tempfile, {}) }.to raise_error(
          described_class::ProcessingError,
          /Document processor API error/
        )
        expect(WebMock).to have_requested(:post, process_url).once
      end
    end
  end
end
