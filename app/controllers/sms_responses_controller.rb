class SmsResponsesController < ApplicationController
  before_action :authenticate_user!
  before_action :set_sms_response, only: [ :show ]

  # GET /sms_responses
  def index
    @sms_responses = SmsResponse.includes(:user)
                                .recent
                                .page(params[:page])
                                .per(50)

    # Filter by user if specified
    if params[:user_id].present?
      @sms_responses = @sms_responses.where(user_id: params[:user_id])
    end

    # Filter by date range if specified
    if params[:start_date].present?
      @sms_responses = @sms_responses.where("received_at >= ?", Date.parse(params[:start_date]))
    end

    if params[:end_date].present?
      @sms_responses = @sms_responses.where("received_at <= ?", Date.parse(params[:end_date]).end_of_day)
    end
  end

  # GET /sms_responses/:id
  def show
    # Additional details for the specific SMS response
  end

  # GET /sms_responses/stats
  def stats
    @total_responses = SmsResponse.count
    @recent_responses = SmsResponse.where(received_at: 7.days.ago..).count
    @users_with_responses = SmsResponse.distinct.count(:user_id)
    @responses_with_media = SmsResponse.with_media.count

    # Response type breakdown
    @response_types = {
      unsubscribe: SmsResponse.where("message_body ILIKE ?", "%stop%").or(
                   SmsResponse.where("message_body ILIKE ?", "%unsubscribe%")).count,
      subscribe: SmsResponse.where("message_body ILIKE ?", "%start%").or(
                 SmsResponse.where("message_body ILIKE ?", "%subscribe%")).count,
      help: SmsResponse.where("message_body ILIKE ?", "%help%").count,
      general: SmsResponse.count - SmsResponse.where("message_body ILIKE ?", "%stop%")
                          .or(SmsResponse.where("message_body ILIKE ?", "%unsubscribe%"))
                          .or(SmsResponse.where("message_body ILIKE ?", "%start%"))
                          .or(SmsResponse.where("message_body ILIKE ?", "%subscribe%"))
                          .or(SmsResponse.where("message_body ILIKE ?", "%help%")).count
    }
  end

  private

  def set_sms_response
    @sms_response = SmsResponse.find(params[:id])
  end
end
