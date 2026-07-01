FactoryBot.define do
  factory :team_invitation do
    email { Faker::Internet.email }
    role { :contributor }
    association :team
    status { :pending }
    user { nil }

    trait :with_user do
      association :user
    end

    trait :accepted do
      status { :accepted }
      with_user
    end

    trait :rejected do
      status { :rejected }
    end

    trait :as_manager do
      role { :manager }
    end

    trait :as_owner do
      role { :owner }
    end
  end
end
