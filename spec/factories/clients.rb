FactoryBot.define do
  factory :client do
    association :user
    association :team, factory: :team
    name { Faker::Company.name }
    address { Faker::Address.street_address }
    city { Faker::Address.city }
    state { Faker::Address.state_abbr }
    zip_code { Faker::Address.zip_code }
    email { Faker::Internet.email }
    phone { Faker::PhoneNumber.phone_number }

    trait :for_user do
      transient do
        owner { nil }
      end

      user { owner }
      team { owner&.teams&.first }
    end
  end
end
