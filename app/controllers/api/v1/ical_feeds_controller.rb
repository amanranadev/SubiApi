class Api::V1::IcalFeedsController < ApplicationController
  skip_before_action :authenticate_user

  def show
    user = User.find_by(ical_token: params[:token])

    if user.nil?
      render plain: "Invalid token", status: :unauthorized
      return
    end

    ical_service = IcalFeedService.new(user)
    ical_content = ical_service.generate

    response.headers["Content-Type"] = "text/calendar; charset=UTF-8"
    response.headers["Content-Disposition"] = 'inline; filename="subi-tasks.ics"'

    render plain: ical_content
  end
end
