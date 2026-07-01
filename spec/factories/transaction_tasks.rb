FactoryBot.define do
  factory :transaction_task do
    due_date { Faker::Date.between(from: Date.today, to: 30.days.from_now) }
    completed { false }
    # Status will be automatically set based on due date via before_save callback
    transaction_task_type { TransactionTask.transaction_task_types.keys.sample }
    description { Faker::Lorem.sentence }
    information { Faker::Lorem.paragraph }
    name { Faker::Lorem.sentence(word_count: 3) }
    association :parent_transaction, factory: :transaction

    trait :completed do
      completed { true }
    end

    trait :past_due do
      due_date { Faker::Date.between(from: (Date.current - 30.days), to: (Date.current - 1.day)) }
    end

    trait :on_track do
      due_date { Faker::Date.between(from: (Date.current + 4.days), to: (Date.current + 30.days)) }
    end

    trait :coming_up do
      due_date { Faker::Date.between(from: Date.current, to: (Date.current + 3.days)) }
    end

    trait :task_type do
      transaction_task_type { 'TASK' }
      association :task
    end

    trait :form_type do
      transaction_task_type { 'FORM' }
    end
  end
end
