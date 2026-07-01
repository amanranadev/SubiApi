FactoryBot.define do
  factory :user do
    email { Faker::Internet.unique.email }
    password { 'password123' }
    name { Faker::Name.first_name }
    last_name { Faker::Name.last_name }
    nickname { Faker::Internet.username }
    picture { Faker::Internet.url }
    onboarding_completed { false }
    started_onboarding { false }
    user_type { 'agent' }
    subscription_plan { SubscriptionPlan.find_or_create_by(name: SubscriptionPlan::FREE) }

    after(:create) do |user|
      user.teams << create(:team) if user.teams.empty?
    end
  end

  trait :with_premium_monthly do
    subscription_plan { SubscriptionPlan.find_or_create_by(name: SubscriptionPlan::PREMIUM_MONTHLY) }
  end

  trait :with_premium_yearly do
    subscription_plan { SubscriptionPlan.find_or_create_by(name: SubscriptionPlan::PREMIUM_YEARLY) }
  end

  trait :completed_onboarding do
    onboarding_completed { true }
    started_onboarding { true }
  end

  trait :admin do
    is_superadmin { true }
  end

  trait :transaction_coordinator do
    user_type { 'transaction_coordinator' }
  end

  trait :both do
    user_type { 'both' }
  end

  trait :agent do
    user_type { 'agent' }
  end
end
