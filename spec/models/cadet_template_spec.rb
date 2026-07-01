require "rails_helper"

RSpec.describe CadetTemplate, type: :model do
  it "is valid with replay data" do
    expect(build(:cadet_template)).to be_valid
  end

  it "requires a name" do
    template = build(:cadet_template, name: "")

    expect(template).not_to be_valid
    expect(template.errors[:name]).to be_present
  end

  it "normalizes invalid replay data" do
    template = build(:cadet_template, actions: nil, schema_fields: nil, latest_values: nil)

    template.validate

    expect(template.actions).to eq([])
    expect(template.schema_fields).to eq([])
    expect(template.latest_values).to eq({})
  end
end
