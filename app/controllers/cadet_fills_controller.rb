class CadetFillsController < ApplicationController
  def resolve
    phrase = params[:phrase].to_s.strip
    if phrase.blank?
      render json: { error: "phrase is required" }, status: :unprocessable_entity
      return
    end

    cadet_service = CadetFillService.new(current_user)
    transaction = cadet_service.resolve_command(
      phrase,
      context_transaction_id: params[:context_transaction_id]
    )

    if transaction.blank?
      commands = cadet_service.cadet_commands_for_context
      render json: {
        error: "No transaction matched that CADET command.",
        available_commands: commands
      }, status: :not_found
      return
    end

    payload = cadet_service.resolve_payload(transaction)
    render json: payload
  end
end
