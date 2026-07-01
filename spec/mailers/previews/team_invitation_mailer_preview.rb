# Preview all emails at http://localhost:3000/rails/mailers/team_invitation_mailer_mailer
class TeamInvitationMailerPreview < ActionMailer::Preview
  # Preview this email at http://localhost:3000/rails/mailers/team_invitation_mailer_mailer/invite
  def invite
    TeamInvitationMailer.invite
  end
end
