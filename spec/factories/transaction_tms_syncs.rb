# frozen_string_literal: true

FactoryBot.define do
  factory :transaction_tms_sync do
    association :synced_transaction, factory: :transaction
    association :rollout_credential
    status { TransactionTmsSync::STATUS_PENDING }
    error_count { 0 }

    trait :synced do
      status { TransactionTmsSync::STATUS_SYNCED }
      external_id { "ext_#{SecureRandom.hex(8)}" }
      last_synced_at { Time.current }
    end

    trait :failed do
      status { TransactionTmsSync::STATUS_FAILED }
      last_error { "Connection timeout" }
      error_count { 1 }
      last_error_at { Time.current }
    end

    trait :deleted do
      status { TransactionTmsSync::STATUS_DELETED }
      external_id { "ext_#{SecureRandom.hex(8)}" }
      last_synced_at { Time.current }
    end

    trait :max_retries do
      status { TransactionTmsSync::STATUS_FAILED }
      error_count { 5 }
      last_error { "Max retries exceeded" }
    end
  end
end
