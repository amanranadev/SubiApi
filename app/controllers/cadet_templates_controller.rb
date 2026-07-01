class CadetTemplatesController < ApplicationController
  before_action :authenticate_user!
  before_action :set_cadet_template, only: [ :update ]

  def index
    @cadet_templates = current_user.cadet_templates.order(created_at: :desc)
    authorize! :read, CadetTemplate
    render "index", formats: :json
  end

  def create
    @cadet_template = current_user.cadet_templates.build(cadet_template_params)
    authorize! :create, @cadet_template

    if @cadet_template.save
      render "show", formats: :json, status: :created
    else
      render json: { errors: @cadet_template.errors.full_messages }, status: :unprocessable_entity
    end
  end

  def update
    authorize! :update, @cadet_template

    if @cadet_template.update(cadet_template_params)
      render "show", formats: :json
    else
      render json: { errors: @cadet_template.errors.full_messages }, status: :unprocessable_entity
    end
  end

  private

  def set_cadet_template
    @cadet_template = current_user.cadet_templates.find(params[:id])
  end

  def cadet_template_params
    raw = params.require(:cadet_template)
    permitted = raw.permit(:name, :source_url, :source_tape_id, :subi_transaction_id)
    permitted[:actions] = normalize_array(raw[:actions])
    permitted[:schema_fields] = normalize_array(raw[:schema_fields])
    permitted[:latest_values] = normalize_hash(raw[:latest_values])
    permitted
  end

  def normalize_array(value)
    return [] unless value.is_a?(Array)

    value.map { |item| normalize_json_value(item) }
  end

  def normalize_hash(value)
    normalized = normalize_json_value(value)
    normalized.is_a?(Hash) ? normalized : {}
  end

  def normalize_json_value(value)
    case value
    when ActionController::Parameters
      value.to_unsafe_h
    when Array
      value.map { |item| normalize_json_value(item) }
    when Hash
      value.transform_values { |item| normalize_json_value(item) }
    else
      value
    end
  end
end
