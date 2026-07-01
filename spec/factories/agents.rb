FactoryBot.define do
  factory :agent do
    association :user, factory: [ :user, :agent ]
    agent_name { Faker::Name.name }
    brokerage_name { Faker::Company.name }
    name_of_team { "Team #{Faker::Name.last_name}" }
    managing_broker_name { Faker::Name.name }
    managing_broker_phone { Faker::PhoneNumber.phone_number }
    phone { Faker::PhoneNumber.phone_number }
    email { Faker::Internet.email }
    website { Faker::Internet.url }
    license { "AG#{Faker::Number.number(digits: 6)}" }
    socials { "@#{Faker::Internet.username}" }

    trait :with_team do
      name_of_team { "Team #{Faker::Name.last_name}" }
    end

    trait :with_managing_broker do
      managing_broker_name { Faker::Name.name }
      managing_broker_phone { Faker::PhoneNumber.phone_number }
    end

    trait :minimal do
      brokerage_name { nil }
      name_of_team { nil }
      managing_broker_name { nil }
      managing_broker_phone { nil }
      website { nil }
      socials { nil }
    end
  end
end
