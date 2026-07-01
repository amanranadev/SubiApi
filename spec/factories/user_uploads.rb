FactoryBot.define do
  factory :user_upload do
    association :user

    transient do
      skip_file_attachment { false }
    end

    after(:build) do |user_upload, evaluator|
      unless evaluator.skip_file_attachment
        user_upload.file.attach(
          io: StringIO.new("test content"),
          filename: 'test.txt',
          content_type: 'text/plain'
        )
      end
    end

    trait :without_file do
      skip_file_attachment { true }
    end
  end
end
