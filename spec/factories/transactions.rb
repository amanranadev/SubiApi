FactoryBot.define do
  factory :transaction do
    amount { Faker::Number.decimal(l_digits: 5, r_digits: 2) }
    description { Faker::Lorem.sentence }
    date { Faker::Date.between(from: 1.year.ago, to: Date.today) }
    address { Faker::Address.full_address }
    transaction_category { Transaction.transaction_categories.keys.sample }
    is_active { true }
    deleted { false }
    user

    trait :with_team do
      team
    end

    trait :with_listing_type do
      listing_type { Transaction.listing_types.keys.sample }
    end

    trait :residential_listing do
      listing_type { 'RESIDENTIAL' }
    end

    trait :vacant_land_listing do
      listing_type { 'VACANT_LAND' }
    end

    trait :manufactured_home_leased_land_listing do
      listing_type { 'MANUFACTURED_HOME_LEASED_LAND' }
    end

    trait :condominium_listing do
      listing_type { 'CONDOMINIUM' }
    end

    trait :psa do
      transaction_category { 'PSA' }
      psa_type { Transaction.psa_types.keys.sample }
    end

    trait :listing do
      transaction_category { 'LISTING' }
    end

    trait :archived do
      is_active { false }
      archived_at { Time.current }
    end

    trait :deleted do
      deleted { true }
      deleted_at { Time.current }
    end

    trait :with_tasks do
      transient do
        tasks_count { 3 }
      end

      after(:create) do |transaction, evaluator|
        create_list(:transaction_task, evaluator.tasks_count, parent_transaction: transaction)
      end
    end
  end
end
