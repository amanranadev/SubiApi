FactoryBot.define do
  factory :user_phone_number do
    phone_number { Faker::PhoneNumber.phone_number }
    association :user
  end
end
