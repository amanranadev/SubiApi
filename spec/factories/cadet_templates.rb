FactoryBot.define do
  factory :cadet_template do
    association :user
    sequence(:name) { |number| "CADET Template #{number}" }
    source_url { "https://example.com/form" }
    source_tape_id { "tape-123" }
    subi_transaction_id { "transaction-123" }
    actions { [ { "type" => "input", "selector" => "#name", "value" => "Kunal" } ] }
    schema_fields { [ { "key" => "name", "label" => "Name", "fieldType" => "text" } ] }
    latest_values { { "name" => "Kunal" } }
  end
end
