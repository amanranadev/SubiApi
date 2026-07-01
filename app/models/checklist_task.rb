class ChecklistTask < ApplicationRecord
  belongs_to :checklist
  has_many :transaction_tasks, dependent: :nullify

  enum :priority, { LOW: 0, MEDIUM: 1, HIGH: 2, URGENT: 3 }

  validates :name, presence: true

  default_scope { order(position: :asc) }
end
