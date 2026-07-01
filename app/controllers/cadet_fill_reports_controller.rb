class CadetFillReportsController < ApplicationController
  def create
    report = cadet_fill_report_params

    Rails.logger.info(
      "[CADET] fill report user=#{current_user.id} " \
      "transaction=#{report[:transaction_id]} filled=#{report[:filled_count]} " \
      "skipped=#{report[:skipped_count]} missing=#{Array(report[:missing_fields]).size}"
    )

    render json: { success: true }, status: :created
  end

  private

  def cadet_fill_report_params
    params.permit(
      :transaction_id,
      :chat_id,
      :platform,
      :filled_count,
      :skipped_count,
      missing_fields: []
    ).to_h.symbolize_keys
  end
end
