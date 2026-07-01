# Extract basic user attributes
json.extract! user, :id, :email, :name, :nickname, :picture, :created_at

# Add camelCase versions of snake_case attributes
json.lastName user.last_name
json.onboardingCompleted user.onboarding_completed
json.startedOnboarding user.started_onboarding
json.userType user.user_type
json.userTypeDisplay user.user_type_display
json.createdAt user.created_at

# Add profile fields
json.licenseNumber user.license_number
json.brokerageName user.brokerage_name
json.managingBroker user.managing_broker
json.phoneNumber user.user_phone_numbers.first&.phone_number
json.website user.website

# Add subscription information
json.subscription user.subscription_plan.name

# Add admin status
json.isSuperadmin user.is_superadmin?

# Add teams information
json.teams user.teams do |team|
  json.id team.id
  json.name team.name
  json.logo team.logo_url
end

json.avatar user.avatar_url
