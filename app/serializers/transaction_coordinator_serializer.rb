class TransactionCoordinatorSerializer
  def initialize(transaction_coordinator)
    @tc = transaction_coordinator
  end

  def as_json
    {
      id: @tc.id,
      company_name: @tc.company_name,
      name_of_individual: @tc.name_of_individual,
      what_counties_serve: @tc.what_counties_serve,
      counties_served: @tc.counties_served,
      phone: @tc.phone,
      email: @tc.email,
      website: @tc.website,
      license: @tc.license,
      socials: @tc.socials,
      avatar_url: @tc.avatar_url,
      display_name: @tc.display_name,
      full_display_name: @tc.full_display_name,
      created_at: @tc.created_at,
      updated_at: @tc.updated_at,
      user: {
        id: @tc.user.id,
        email: @tc.user.email,
        name: @tc.user.name,
        user_type: @tc.user.user_type
      }
    }
  end
end
