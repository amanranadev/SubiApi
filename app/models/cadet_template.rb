class CadetTemplate < ApplicationRecord
  belongs_to :user

  before_validation :normalize_replay_data

  validates :name, presence: true

  private

  def normalize_replay_data
    self.actions = [] unless actions.is_a?(Array)
    self.schema_fields = [] unless schema_fields.is_a?(Array)
    self.latest_values = {} unless latest_values.is_a?(Hash)
  end
end
