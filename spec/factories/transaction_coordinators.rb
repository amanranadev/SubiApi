FactoryBot.define do
  factory :transaction_coordinator do
    association :user, factory: [ :user, :transaction_coordinator ]
    company_name { Faker::Company.name }
    name_of_individual { Faker::Name.name }
    what_counties_serve { "King, Pierce, Snohomish" }
    phone { Faker::PhoneNumber.phone_number }
    email { Faker::Internet.email }
    website { Faker::Internet.url }
    license { "TC#{Faker::Number.number(digits: 6)}" }
    socials { "@#{Faker::Internet.username}" }

    trait :multiple_counties do
      what_counties_serve { "King, Pierce, Snohomish, Thurston, Kitsap" }
    end

    trait :single_county do
      what_counties_serve { "King" }
    end

    trait :minimal do
      website { nil }
      socials { nil }
      what_counties_serve { nil }
    end
  end
end
