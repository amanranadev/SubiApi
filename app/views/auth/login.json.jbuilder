json.token @token
json.user do
  json.id @user.id
  json.email @user.email
  json.name @user.name
  json.lastName @user.last_name
  json.nickname @user.nickname
  json.picture @user.picture
  json.subscription @user.subscription_plan&.name
  json.onboardingCompleted @user.onboarding_completed
  json.startedOnboarding @user.started_onboarding
  json.isSuperadmin @user.is_superadmin?
  json.teams @teams_hash
end
json.message @message
