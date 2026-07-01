FactoryBot.define do
  factory :contact do
    association :user
    vendor_type { 'Electrician' }
    company_name { Faker::Company.name }
    individual_name { Faker::Name.name }
    phone_number { Faker::PhoneNumber.phone_number }
    email { Faker::Internet.email }
    website { Faker::Internet.url }
    license { "LIC#{Faker::Number.number(digits: 6)}" }
    notes { Faker::Lorem.paragraph }
    is_favorite { false }
    external_id { nil }
    external_provider { nil }

    trait :favorite do
      is_favorite { true }
    end

    trait :gmail_imported do
      external_id { "people/#{Faker::Alphanumeric.alphanumeric(number: 10)}" }
      external_provider { 'gmail' }
    end

    trait :outlook_imported do
      external_id { Faker::Alphanumeric.alphanumeric(number: 10) }
      external_provider { 'outlook' }
    end

    trait :electrician do
      vendor_type { 'Electrician' }
    end

    trait :hvac do
      vendor_type { 'Hvac' }
    end

    trait :pest_control do
      vendor_type { 'Pest Control' }
    end

    trait :home_insurance_agent do
      vendor_type { 'Home Insurance Agents' }
    end

    trait :septic_company do
      vendor_type { 'Septic Company' }
    end

    trait :general_contractor do
      vendor_type { 'General Contractors/Handyman' }
    end

    trait :well_inspector do
      vendor_type { 'Well Inspectors' }
    end
  end
end
