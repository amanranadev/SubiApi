FactoryBot.define do
  factory :sms_response do
    user { nil }
    message_sid { "MyString" }
    from_phone { "MyString" }
    to_phone { "MyString" }
    message_body { "MyText" }
    media_urls { "" }
    received_at { "2025-10-08 19:53:31" }
  end
end
