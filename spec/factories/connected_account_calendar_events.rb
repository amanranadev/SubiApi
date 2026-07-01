FactoryBot.define do
  factory :connected_account_calendar_event do
    transaction_task
    connected_account
    external_event_id { "event_#{SecureRandom.hex(8)}" }
    external_calendar_id { "calendar_#{SecureRandom.hex(8)}" }
  end
end
