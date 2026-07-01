FactoryBot.define do
  factory :checklist do
    name { Faker::Lorem.sentence(word_count: 3) }
    description { Faker::Lorem.paragraph }
    is_global { false }
    association :user

    trait :global do
      is_global { true }
      user { nil }
    end

    trait :with_team do
      association :team
    end

    trait :with_tasks do
      after(:create) do |checklist|
        create_list(:checklist_task, 3, checklist: checklist)
      end
    end
  end
end
