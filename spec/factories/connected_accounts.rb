FactoryBot.define do
  factory :connected_account do
    association :user
    provider { "google_oauth2" }
    uid { SecureRandom.uuid }
    picture { "https://example.com/avatar.jpg" }
    auth_data do
      {
        name: Faker::Name.first_name,
        last_name: Faker::Name.last_name,
        nickname: Faker::Internet.username,
        email: Faker::Internet.email,
        token: "valid_access_token",
        refresh_token: "valid_refresh_token",
        expires_at: (Time.now + 1.hour).to_i * 1000
      }
    end

    trait :google do
      provider { "google_oauth2" }
    end

    trait :microsoft do
      provider { "microsoft_graph" }
      auth_data do
        {
          name: Faker::Name.first_name,
          last_name: Faker::Name.last_name,
          nickname: Faker::Internet.username,
          email: Faker::Internet.email,
          token: "valid_microsoft_token",
          refresh_token: "refresh_token",
          expires_at: (Time.now + 1.day).to_i * 1000
        }
      end
    end

    trait :with_picture do
      picture { "https://example.com/avatar.jpg" }
    end

    trait :with_selected_calendar do
      selected_calendar_id { "calendar_#{SecureRandom.hex(8)}" }
      selected_calendar_name { "My Calendar" }
    end
  end
end
