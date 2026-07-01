class JobStatusChannel < ApplicationCable::Channel
  def subscribed
    return reject unless current_user

    stream_for current_user

    if current_user.teams.any?
      current_user.teams.each do |team|
        stream_from "job_status_team_#{team.id}"
      end
    end

    transmit({
      type: "subscription_confirmed",
      user_id: current_user.id,
      timestamp: Time.current
    })
  end

  def unsubscribed
    # Clean up subscriptions
  end
end
