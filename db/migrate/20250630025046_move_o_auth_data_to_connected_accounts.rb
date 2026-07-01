class MoveOAuthDataToConnectedAccounts < ActiveRecord::Migration[8.0]
  def up
    # Find all users with OAuth data
    User.where.not(provider: nil, uid: nil).find_each do |user|
      # Create a connected account for each user
      ConnectedAccount.create!(
        user_id: user.id,
        provider: user.provider,
        uid: user.uid,
        picture: user.picture,
        auth_data: { # Store any additional OAuth data here
          name: user.name,
          last_name: user.last_name,
          nickname: user.nickname
        }
      )
    end
  end

  def down
    # Remove all connected accounts
    ConnectedAccount.destroy_all
  end
end
