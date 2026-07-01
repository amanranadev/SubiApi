json.data do
  json.id @user.id
  json.type "user"
  json.attributes do
    json.email @user.email
    json.name @user.name
    json.last_name @user.last_name
    json.lastName @user.last_name
    json.nickname @user.nickname
    json.picture @user.picture
    json.onboardingCompleted @user.onboarding_completed
    json.startedOnboarding @user.started_onboarding
    json.subscription @user.subscription_plan.name
    json.created_at @user.created_at
    json.createdAt @user.created_at
  end
end
