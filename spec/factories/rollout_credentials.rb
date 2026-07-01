# frozen_string_literal: true

FactoryBot.define do
  factory :rollout_credential do
    association :user
    credential_id { SecureRandom.uuid }
    app_key { RolloutCredential::DOTLOOP }

    trait :dotloop do
      app_key { RolloutCredential::DOTLOOP }
    end

    trait :skyslope do
      app_key { RolloutCredential::SKYSLOPE }
    end
  end
end
