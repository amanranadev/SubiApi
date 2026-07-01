require 'rails_helper'

RSpec.describe Ai::AiService do
  let(:api_key) { 'test_api_key' }

  before do
    # Mock Rails credentials to return the API key
    allow(Rails.application.credentials).to receive(:dig).with(:openai, :api_key).and_return(api_key)

    # Mock environment variable as fallback
    allow(ENV).to receive(:[]).with(anything).and_call_original
    allow(ENV).to receive(:[]).with('OPENAI_API_KEY').and_return(nil)

    # Mock RubyLLM models refresh to avoid HTTP requests
    allow(RubyLLM.models).to receive(:refresh!).and_return(nil)

    # Stub Rails logger to prevent actual logging during tests
    allow(Rails.logger).to receive(:info)
    allow(Rails.logger).to receive(:error)
    allow(Rails.logger).to receive(:warn)
  end

  describe '#initialize', :vcr do
    it 'initializes successfully with API key' do
      # Mock RubyLLM.chat to return a mock chat object
      mock_chat = double('RubyLLM::Chat')
      allow(mock_chat).to receive(:with_instructions).and_return(mock_chat)
      allow(mock_chat).to receive(:with_schema).and_return(mock_chat)
      allow(mock_chat).to receive(:with_temperature).and_return(mock_chat)
      allow(mock_chat).to receive(:with_top_p).and_return(mock_chat)
      allow(mock_chat).to receive(:respond_to?).with(:with_top_p).and_return(true)
      allow(RubyLLM).to receive(:chat).and_return(mock_chat)

      expect { described_class.new }.not_to raise_error
    end

    context 'when API key is missing' do
      before do
        allow(Rails.application.credentials).to receive(:dig).with(:openai, :api_key).and_return(nil)
        allow(ENV).to receive(:[]).with('OPENAI_API_KEY').and_return(nil)
      end

      it 'raises an error' do
        expect { described_class.new }.to raise_error(StandardError, 'OpenAI API key is not set.')
      end
    end
  end

  describe '#analyze_text_content' do
    let(:service) do
      # Mock the service initialization to avoid HTTP requests
      mock_chat = double('RubyLLM::Chat')
      allow(mock_chat).to receive(:with_instructions).and_return(mock_chat)
      allow(mock_chat).to receive(:with_schema).and_return(mock_chat)
      allow(mock_chat).to receive(:with_temperature).and_return(mock_chat)
      allow(mock_chat).to receive(:with_top_p).and_return(mock_chat)
      allow(mock_chat).to receive(:respond_to?).with(:with_top_p).and_return(true)
      allow(RubyLLM).to receive(:chat).and_return(mock_chat)
      allow(RubyLLM.models).to receive(:refresh!).and_return(nil)

      # Create service instance with mocked dependencies
      service_instance = Ai::AiService.new
      # Replace the @chat instance variable with our mock
      service_instance.instance_variable_set(:@chat, mock_chat)
      service_instance
    end
    let(:sample_text) { "This is a sample PSA document text for testing." }

    before do
      # Disable evidence-based processing for these tests to use legacy path
      allow(ENV).to receive(:[]).with('DISABLE_EVIDENCE_BASED_PROCESSING').and_return('true')
    end

    it 'analyzes PSA text content with PSA system instructions' do
      # Mock the RubyLLM chat responses for three-pass extraction
      pass1_response = double('response', content: '{"forms": [], "dateClauses": []}')
      pass2_response = double('response', content: '{"property_address": "123 Test St", "forms": [], "dateClauses": []}')
      pass3_response = double('response', content: '{"buyersandsellers": [{"buyers": [], "sellers": []}]}')

      # Mock chats for all three passes
      mock_chat_pass1 = double('RubyLLM::Chat')
      mock_chat_pass2 = double('RubyLLM::Chat')
      mock_chat_pass3 = double('RubyLLM::Chat')
      allow(mock_chat_pass1).to receive(:ask).with(any_args).and_return(pass1_response)
      allow(mock_chat_pass2).to receive(:ask).with(any_args).and_return(pass2_response)
      allow(mock_chat_pass3).to receive(:ask).with(any_args).and_return(pass3_response)

      allow(service).to receive(:create_chat_for_pass1).with('PSA').and_return(mock_chat_pass1)
      allow(service).to receive(:create_chat_for_document_type).with('PSA').and_return(mock_chat_pass2, mock_chat_pass3)

      result = service.analyze_text_content("Sample PSA text content", { 'transaction_category' => 'PSA', 'use_evidence_based_processing' => false })

      expect(result).to be_present
      expect(mock_chat_pass1).to have_received(:ask).at_least(:once)
      expect(mock_chat_pass2).to have_received(:ask).at_least(:once)
      expect(mock_chat_pass3).to have_received(:ask).at_least(:once)
      expect(service).to have_received(:create_chat_for_pass1).with('PSA')
      expect(service).to have_received(:create_chat_for_document_type).with('PSA').twice
    end

    it 'analyzes LISTING text content with LISTING system instructions' do
      # Mock the RubyLLM chat responses for three-pass extraction
      pass1_response = double('response', content: '{"forms": [], "dateClauses": []}')
      pass2_response = double('response', content: '{"listing_price": 500000, "forms": [], "dateClauses": []}')
      pass3_response = double('response', content: '{"buyersandsellers": [{"buyers": [], "sellers": []}]}')

      # Mock chats for all three passes
      mock_chat_pass1 = double('RubyLLM::Chat')
      mock_chat_pass2 = double('RubyLLM::Chat')
      mock_chat_pass3 = double('RubyLLM::Chat')
      allow(mock_chat_pass1).to receive(:ask).with(any_args).and_return(pass1_response)
      allow(mock_chat_pass2).to receive(:ask).with(any_args).and_return(pass2_response)
      allow(mock_chat_pass3).to receive(:ask).with(any_args).and_return(pass3_response)

      allow(service).to receive(:create_chat_for_pass1).with('LISTING').and_return(mock_chat_pass1)
      allow(service).to receive(:create_chat_for_document_type).with('LISTING').and_return(mock_chat_pass2, mock_chat_pass3)

      result = service.analyze_text_content("Sample LISTING text content", { 'transaction_category' => 'LISTING', 'listing_type' => 'RESIDENTIAL', 'use_evidence_based_processing' => false })

      expect(result).to be_present
      expect(mock_chat_pass1).to have_received(:ask).at_least(:once)
      expect(mock_chat_pass2).to have_received(:ask).at_least(:once)
      expect(mock_chat_pass3).to have_received(:ask).at_least(:once)
      expect(service).to have_received(:create_chat_for_pass1).with('LISTING')
      expect(service).to have_received(:create_chat_for_document_type).with('LISTING').at_least(:twice)
    end

    it 'defaults to PSA instructions when no transaction_category is provided' do
      # Mock the RubyLLM chat responses for three-pass extraction
      pass1_response = double('response', content: '{"forms": [], "dateClauses": []}')
      pass2_response = double('response', content: '{"property_address": "123 Test St", "forms": [], "dateClauses": []}')
      pass3_response = double('response', content: '{"buyersandsellers": [{"buyers": [], "sellers": []}]}')

      # Mock chats for all three passes
      mock_chat_pass1 = double('RubyLLM::Chat')
      mock_chat_pass2 = double('RubyLLM::Chat')
      mock_chat_pass3 = double('RubyLLM::Chat')
      allow(mock_chat_pass1).to receive(:ask).with(any_args).and_return(pass1_response)
      allow(mock_chat_pass2).to receive(:ask).with(any_args).and_return(pass2_response)
      allow(mock_chat_pass3).to receive(:ask).with(any_args).and_return(pass3_response)

      allow(service).to receive(:create_chat_for_pass1).with('PSA').and_return(mock_chat_pass1)
      allow(service).to receive(:create_chat_for_document_type).with('PSA').and_return(mock_chat_pass2, mock_chat_pass3)

      result = service.analyze_text_content("Sample text content", { 'use_evidence_based_processing' => false })

      expect(result).to be_present
      expect(mock_chat_pass1).to have_received(:ask).at_least(:once)
      expect(mock_chat_pass2).to have_received(:ask).at_least(:once)
      expect(mock_chat_pass3).to have_received(:ask).at_least(:once)
      expect(service).to have_received(:create_chat_for_pass1).with('PSA')
      expect(service).to have_received(:create_chat_for_document_type).with('PSA').twice
    end
  end
end
