class ContactsController < ApplicationController
  before_action :authenticate_user!
  before_action :set_contact, only: [ :show, :update, :destroy, :toggle_favorite ]

  # GET /contacts
  def index
    @contacts = current_user.contacts

    # Apply filters
    @contacts = @contacts.by_vendor_type(params[:vendor_type]) if params[:vendor_type].present?
    @contacts = @contacts.by_provider(params[:provider]) if params[:provider].present?
    @contacts = @contacts.favorites if params[:favorites] == "true"
    @contacts = @contacts.search(params[:search]) if params[:search].present?

    # Apply sorting
    sort_by = params[:sort_by] || "created_at"
    sort_direction = params[:sort_direction] || "desc"

    case sort_by
    when "name"
      @contacts = @contacts.order("COALESCE(individual_name, company_name) #{sort_direction}")
    when "vendor_type"
      @contacts = @contacts.order(vendor_type: sort_direction)
    when "is_favorite"
      @contacts = @contacts.order(is_favorite: sort_direction, created_at: :desc)
    else
      @contacts = @contacts.order(created_at: sort_direction)
    end

    render "index", formats: :json
  end

  # GET /contacts/:id
  def show
    render "show", formats: :json
  end

  # POST /contacts
  def create
    @contact = current_user.contacts.build(contact_params)

    if @contact.save
      render "create", status: :created
    else
      render json: { errors: @contact.errors.full_messages }, status: :unprocessable_entity
    end
  end

  # PUT /contacts/:id
  def update
    if @contact.update(contact_params)
      render "update", formats: :json
    else
      render json: { errors: @contact.errors.full_messages }, status: :unprocessable_entity
    end
  end

  # DELETE /contacts/:id
  def destroy
    @contact.destroy
    render json: { message: "Contact deleted successfully" }
  end

  # PATCH /contacts/:id/toggle_favorite
  def toggle_favorite
    @contact.update(is_favorite: !@contact.is_favorite)
    render "toggle_favorite", formats: :json
  end

  # POST /contacts/import
  def import
    contacts_data = params[:contacts] || []
    imported_contacts = []
    errors = []

    contacts_data.each do |contact_data|
      contact = current_user.contacts.build(contact_params_from_import(contact_data))

      if contact.save
        imported_contacts << contact
      else
        errors << { contact: contact_data, errors: contact.errors.full_messages }
      end
    end

    if errors.empty?
      render json: {
        message: "#{imported_contacts.count} contacts imported successfully",
        imported_contacts: imported_contacts.map { |c| ContactSerializer.new(c).as_json }
      }
    else
      render json: {
        message: "#{imported_contacts.count} contacts imported, #{errors.count} failed",
        imported_contacts: imported_contacts.map { |c| ContactSerializer.new(c).as_json },
        errors: errors
      }, status: :partial_content
    end
  end

  # POST /contacts/import_from_provider
  def import_from_provider
    provider = params[:provider]
    connected_account = current_user.connected_accounts.find_by(provider: provider)

    unless connected_account
      return render json: { error: "No connected account found for #{provider}" }, status: :not_found
    end

    service = ContactImportService.new(current_user, connected_account)
    result = service.import_contacts

    if result[:success]
      render json: {
        message: "Successfully imported #{result[:count]} contacts from #{provider}",
        imported_count: result[:count],
        contacts: result[:contacts].map { |c| ContactSerializer.new(c).as_json }
      }
    else
      render json: { error: result[:error] }, status: :unprocessable_entity
    end
  end

  # GET /contacts/search
  def search
    query = params[:q]
    return render json: { contacts: [] } if query.blank?

    @contacts = current_user.contacts.search(query).limit(20)
    render "search", formats: :json
  end

  # GET /contacts/search_provider
  def search_provider
    provider = params[:provider]
    query = params[:q]

    return render json: { contacts: [] } if query.blank?

    connected_account = current_user.connected_accounts.find_by(provider: provider)

    unless connected_account
      return render json: { error: "No connected account found for #{provider}" }, status: :not_found
    end

    service = ContactImportService.new(current_user, connected_account)
    result = service.search_contacts(query)

    if result[:success]
      render json: {
        contacts: result[:contacts],
        count: result[:count],
        provider: provider
      }
    else
      render json: { error: result[:error] }, status: :unprocessable_entity
    end
  end

  # GET /contacts/stats
  def stats
    stats = {
      total_contacts: current_user.contacts.count,
      favorite_contacts: current_user.contacts.favorites.count,
      imported_contacts: current_user.contacts.where.not(external_id: nil).count,
      manual_contacts: current_user.contacts.where(external_id: nil).count,
      ai_categorized_contacts: current_user.contacts.ai_categorized.count,
      high_confidence_ai_contacts: current_user.contacts.high_confidence.count,
      by_vendor_type: current_user.contacts.group(:vendor_type).count,
      by_provider: current_user.contacts.group(:external_provider).count
    }

    render json: stats
  end

  # POST /contacts/ai_match
  def ai_match
    provider = params[:provider] || "google_oauth2"
    connected_account = current_user.connected_accounts.find_by(provider: provider)

    unless connected_account
      # Return success with skip flag instead of error - allows graceful degradation
      # when user hasn't connected a Google account
      return render json: {
        skipped: true,
        reason: "no_connected_account",
        provider: provider,
        message: "Connect a Google account to enable AI contact matching"
      }
    end

    # Start the AI contact matching job
    AiContactMatchingJob.perform_later(current_user.id, connected_account.id)

    render json: {
      message: "AI contact matching job started. You'll be notified when it's complete.",
      job_type: "ai_contact_matching",
      provider: provider
    }
  end

  # GET /contacts/ai_matches
  def ai_matches
    @contacts = current_user.contacts.ai_categorized.high_confidence
                           .order(ai_confidence: :desc)

    # Group by vendor type
    grouped_contacts = @contacts.group_by(&:vendor_type)

    render json: {
      contacts: @contacts.map { |c| ContactSerializer.new(c).as_json },
      grouped_by_type: grouped_contacts.transform_values { |contacts|
        contacts.map { |c| ContactSerializer.new(c).as_json }
      },
      total_matches: @contacts.count,
      categories_found: grouped_contacts.keys
    }
  end

  private

  def set_contact
    @contact = current_user.contacts.find(params[:id])
  end

  def contact_params
    params.require(:contact).permit(
      :vendor_type,
      :company_name,
      :individual_name,
      :phone_number,
      :email,
      :website,
      :license,
      :notes,
      :is_favorite,
      :external_id,
      :external_provider
    )
  end

  def contact_params_from_import(contact_data)
    contact_data.permit(
      :vendor_type,
      :company_name,
      :individual_name,
      :phone_number,
      :email,
      :website,
      :license,
      :notes,
      :is_favorite,
      :external_id,
      :external_provider
    )
  end
end
