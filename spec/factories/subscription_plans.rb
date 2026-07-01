FactoryBot.define do
  factory :subscription_plan do
    sequence(:name) { |n| "PLAN_#{n}" }

    trait :free do
      name { SubscriptionPlan::FREE }
    end

    trait :premium_monthly do
      name { SubscriptionPlan::PREMIUM_MONTHLY }
    end

    trait :premium_yearly do
      name { SubscriptionPlan::PREMIUM_YEARLY }
    end
  end
end
