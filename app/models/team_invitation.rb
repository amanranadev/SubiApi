class TeamInvitation < ApplicationRecord
  belongs_to :team
  belongs_to :user, optional: true
  belongs_to :invited_by, class_name: "User", optional: true

  enum :role, { contributor: 0, manager: 1, owner: 2 }
  enum :status, { pending: 0, accepted: 1, rejected: 2 }

  validates :email, presence: true, format: { with: URI::MailTo::EMAIL_REGEXP }
  validates :role, presence: true
  validates :team_id, presence: true
  validate :inviter_cannot_invite_self, if: -> { invited_by.present? && email.present? }
  validate :cannot_invite_existing_team_member, if: -> { team.present? && email.present? && pending? && new_record? }
  validate :cannot_invite_user_with_pending_invitation, if: -> { team.present? && email.present? && new_record? }

  # Generate a secure token for invitation URLs that expires in 2 weeks
  generates_token_for :invitation, expires_in: 2.weeks

  scope :pending, -> { where(status: :pending) }

  def accept(user)
    transaction do
      update!(status: :accepted, user: user)
      team.team_users.create!(user: user, role: role)
    end
  end

  def reject
    update!(status: :rejected)
  end

  private

  def inviter_cannot_invite_self
    if invited_by.email.downcase == email.downcase
      errors.add(:email, "cannot be your own email address")
    end
  end

  def cannot_invite_existing_team_member
    # Get primary emails of team members
    team_member_emails = team.users.pluck(:email).map(&:downcase)

    if team_member_emails.include?(email.downcase)
      errors.add(:email, "already belongs to a team member")
    end
  end

  def cannot_invite_user_with_pending_invitation
    # Check if there's already a pending invitation for this email in this team
    existing_invitation = team.team_invitations.pending.where("LOWER(email) = ?", email.downcase).first

    if existing_invitation.present?
      errors.add(:email, "already has a pending invitation")
    end
  end
end
