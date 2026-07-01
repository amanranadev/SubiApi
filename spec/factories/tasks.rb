FactoryBot.define do
  factory :task do
    name { Faker::Lorem.sentence(word_count: 3) }
    description { Faker::Lorem.paragraph }
    information { Faker::Lorem.paragraph }
    transaction_task_type { Task.transaction_task_types.keys.sample }

    trait :task_type do
      transaction_task_type { 'TASK' }
    end

    trait :form_type do
      transaction_task_type { 'FORM' }
    end

    trait :with_listing_type do
      listing_type { Task.listing_types.keys.sample }
    end

    trait :residential do
      listing_type { 'RESIDENTIAL' }
    end

    trait :vacant_land do
      listing_type { 'VACANT_LAND' }
    end

    trait :manufactured_home_leased_land do
      listing_type { 'MANUFACTURED_HOME_LEASED_LAND' }
    end

    trait :condominium do
      listing_type { 'CONDOMINIUM' }
    end
  end
end
