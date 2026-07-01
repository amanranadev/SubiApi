class ContactSerializer
  def initialize(contact)
    @contact = contact
  end

  def as_json
    {
      id: @contact.id,
      vendor_type: @contact.vendor_type,
      company_name: @contact.company_name,
      individual_name: @contact.individual_name,
      phone_number: @contact.phone_number,
      email: @contact.email,
      website: @contact.website,
      license: @contact.license,
      notes: @contact.notes,
      is_favorite: @contact.is_favorite,
      external_id: @contact.external_id,
      external_provider: @contact.external_provider,
      display_name: @contact.display_name,
      full_name: @contact.full_name,
      is_imported: @contact.is_imported?,
      provider_display_name: @contact.provider_display_name,
      ai_categorized: @contact.ai_categorized?,
      ai_confidence: @contact.ai_confidence,
      ai_reasoning: @contact.ai_reasoning,
      confidence_percentage: @contact.confidence_percentage,
      high_confidence_ai: @contact.high_confidence_ai?,
      created_at: @contact.created_at,
      updated_at: @contact.updated_at,
      user: {
        id: @contact.user.id,
        email: @contact.user.email,
        name: @contact.user.name
      }
    }
  end
end
