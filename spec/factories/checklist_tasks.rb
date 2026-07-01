FactoryBot.define do
  factory :checklist_task do
    association :checklist
    name { Faker::Lorem.sentence(word_count: 4) }
    days_offset { Faker::Number.between(from: -30, to: 60) }
    priority { ChecklistTask.priorities.keys.sample }
    sequence(:position)
  end
end
