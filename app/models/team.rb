class Team < ApplicationRecord
  has_many :team_users
  has_many :users, through: :team_users
  has_many :transactions
  has_many :team_invitations
  has_many :clients
  has_many :notification_triggers
  has_many :team_notification_types

  has_one_attached :logo

  def owner
    team_users.find_by(role: :owner)&.user
  end

  def managers
    team_users.where(role: :manager).map(&:user)
  end

  def logo_url(expires_in: 1.hour)
    return nil unless logo.attached?

    if logo.blob.service.class.name == "ActiveStorage::Service::S3Service"
      logo.blob.service.url(
        logo.blob.key,
        expires_in: expires_in,
        filename: logo.filename,
        disposition: "inline",
        content_type: logo.content_type
      )
    else
      Rails.application.routes.url_helpers.rails_blob_url(logo, only_path: false, host: ENV["BACKEND_URL"])
    end
  end
end
