class TeamUser < ApplicationRecord
  belongs_to :user
  belongs_to :team
  enum :role, { contributor: 0, manager: 1, owner: 2 }
end
