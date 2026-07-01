require "rails_helper"

RSpec.describe ChatService do
  let(:user) { create(:user) }
  let(:chat_service) { described_class.new(user) }
  let(:openai_client) { instance_double(OpenAI::Client) }
  let(:job_id) { "job-123" }
  let(:fallback_message) do
    "I apologize, but I encountered an issue processing your request. Please try again."
  end

  let(:user_chat) do
    chat = user.user_chats.create!(title: "New chat", status: :active)
    chat.add_message("user", "Please draft an escrow email")
    chat
  end

  let(:stub_context) do
    {
      user_info: { name: "Test User", email: "test@example.com", user_type: "agent" },
      transactions: [],
      urgent_tasks: [],
      teams: [],
      contacts: [],
      uploads: []
    }
  end

  before do
    chat_service.instance_variable_set(:@openai_client, openai_client)
    allow(chat_service).to receive(:build_user_context).and_return(stub_context)
    allow(JobNotificationService).to receive(:broadcast_streaming_update)
  end

  describe "#process_message_with_streaming" do
    it "skips assistant fallback text when a draft tool succeeded and the model returns blank content" do
      allow(chat_service).to receive(:execute_function_call)
        .with("draft_escrow_email", anything, anything)
        .and_return({ draft_id: SecureRandom.uuid }.to_json)
      allow(chat_service).to receive(:stream_response_in_chunks)

      tool_call_response = {
        "choices" => [
          {
            "message" => {
              "tool_calls" => [
                {
                  "id" => "tool-1",
                  "function" => {
                    "name" => "draft_escrow_email",
                    "arguments" => "{}"
                  }
                }
              ]
            }
          }
        ]
      }
      blank_terminal_response = {
        "choices" => [
          {
            "message" => {
              "content" => ""
            }
          }
        ]
      }

      allow(openai_client).to receive(:chat).and_return(tool_call_response, blank_terminal_response)

      response = chat_service.process_message_with_streaming(user_chat, "Open escrow", job_id)

      expect(response).to be_nil
      expect(chat_service).not_to have_received(:stream_response_in_chunks)

      user_chat.reload
      expect(user_chat.messages.count).to eq(1)
      expect(user_chat.messages.none? { |message| message["role"] == "assistant" }).to be(true)
    end

    it "keeps existing fallback behavior when no draft tool succeeded and the model stays blank" do
      allow(chat_service).to receive(:stream_response_in_chunks)

      blank_response = {
        "choices" => [
          {
            "message" => {
              "content" => ""
            }
          }
        ]
      }

      allow(openai_client).to receive(:chat).and_return(*Array.new(10) { blank_response })

      response = chat_service.process_message_with_streaming(user_chat, "Open escrow", job_id)

      expect(response).to eq(fallback_message)
      expect(chat_service).to have_received(:stream_response_in_chunks).with(fallback_message, job_id)

      user_chat.reload
      assistant_messages = user_chat.messages.select { |message| message["role"] == "assistant" }
      expect(assistant_messages.last["content"]).to eq(fallback_message)
    end
  end
end
