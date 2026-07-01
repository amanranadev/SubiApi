class UserChat < ApplicationRecord
  belongs_to :user

  validates :title, presence: true
  validates :status, presence: true

  validate :messages_must_be_array

  enum :status, { active: 0, archived: 1, deleted: 2 }

  # Scope for active chats
  scope :active, -> { where(status: :active) }
  scope :archived, -> { where(status: :archived) }
  scope :recent, -> { order(updated_at: :desc) }

  # Add a message to the chat
  def add_message(role, content)
    new_message = {
      id: SecureRandom.uuid,
      role: role,
      content: content,
      timestamp: Time.current.iso8601
    }

    self.messages << new_message
    save!
  end

  # Get the last message in the chat
  def last_message
    messages.last if messages.any?
  end

  # Get the number of messages in the chat
  def message_count
    messages.length
  end

  # Check if the chat has any messages
  def has_messages?
    messages.any?
  end

  # Archive the chat
  def archive!
    update!(status: :archived)
  end

  # Soft delete the chat
  def soft_delete!
    update!(status: :deleted)
  end

  # Restore a deleted chat
  def restore!
    update!(status: :active)
  end

  # Get messages from a specific role
  def messages_by_role(role)
    messages.select { |msg| msg["role"] == role }
  end

  # Get user messages only
  def user_messages
    messages_by_role("user")
  end

  # Get assistant messages only
  def assistant_messages
    messages_by_role("assistant")
  end

  # Check if chat has any assistant responses
  def has_assistant_responses?
    assistant_messages.any?
  end

  # Get the last assistant message
  def last_assistant_message
    assistant_messages.last
  end

  # Get conversation summary (first few words of first message)
  def conversation_summary
    return "New chat" unless has_messages?

    first_message = messages.first
    content = first_message["content"]
    words = content.split
    words.length > 5 ? "#{words.first(5).join(' ')}..." : content
  end

  private

  def messages_must_be_array
    unless messages.is_a?(Array)
      errors.add(:messages, "must be an array")
    end
  end
end
