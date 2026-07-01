class UserSerializer
  def initialize(user)
    @user = user
  end

  def as_json
    {
      id: @user.id,
      email: @user.email,
      name: @user.name,
      last_name: @user.last_name,
      nickname: @user.nickname,
      full_name: @user.full_name,
      picture: @user.picture,
      user_type: @user.user_type,
      user_type_display: @user.user_type_display,
      onboarding_completed: @user.onboarding_completed,
      started_onboarding: @user.started_onboarding,
      is_superadmin: @user.is_superadmin?,
      license_number: @user.license_number,
      brokerage_name: @user.brokerage_name,
      managing_broker: @user.managing_broker,
      phone_number: @user.user_phone_numbers.first&.phone_number,
      website: @user.website,
      avatar_url: @user.avatar_url,
      connected_providers: @user.connected_providers,
      has_stripe_customer: @user.has_stripe_customer?,
      created_at: @user.created_at,
      updated_at: @user.updated_at
    }
  end
end
