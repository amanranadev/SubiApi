require "rails_helper"

RSpec.describe "CadetTemplates", type: :request do
  let(:user) { create(:user) }
  let(:other_user) { create(:user) }
  let(:headers) { auth_headers(user).first.merge("Content-Type" => "application/json") }
  let(:template_params) do
    {
      cadet_template: {
        name: "Closing Form",
        source_url: "https://example.com/closing",
        source_tape_id: "tape-456",
        subi_transaction_id: "transaction-456",
        actions: [ { type: "input", selector: "#buyer", value: "Alex" } ],
        schema_fields: [ { key: "buyer", label: "Buyer", fieldType: "text", options: [] } ],
        latest_values: { buyer: "Alex" }
      }
    }
  end

  describe "GET /cadet_templates" do
    it "requires authentication" do
      get "/cadet_templates"

      expect(response).to have_http_status(:unauthorized)
    end

    it "returns only the current user's templates" do
      own_template = create(:cadet_template, user: user)
      create(:cadet_template, user: other_user)

      get "/cadet_templates", headers: headers

      expect(response).to have_http_status(:ok)
      expect(json["success"]).to be(true)
      expect(json["data"].pluck("id")).to eq([ own_template.id ])
    end
  end

  describe "POST /cadet_templates" do
    it "creates a private template and returns camel-cased replay data" do
      expect do
        post "/cadet_templates", params: template_params.to_json, headers: headers
      end.to change(user.cadet_templates, :count).by(1)

      expect(response).to have_http_status(:created)
      expect(json).to include(
        "success" => true,
        "name" => "Closing Form",
        "sourceUrl" => "https://example.com/closing",
        "sourceTapeId" => "tape-456",
        "subiTransactionId" => "transaction-456",
        "latestValues" => { "buyer" => "Alex" }
      )
      expect(json["actions"].first["selector"]).to eq("#buyer")
      expect(json["schemaFields"].first["fieldType"]).to eq("text")
    end

    it "rejects a blank name" do
      invalid_params = template_params.deep_merge(cadet_template: { name: "" })

      post "/cadet_templates", params: invalid_params.to_json, headers: headers

      expect(response).to have_http_status(:unprocessable_entity)
      expect(json["errors"]).to be_present
    end
  end

  describe "PUT /cadet_templates/:id" do
    it "updates the current user's template" do
      template = create(:cadet_template, user: user)

      put "/cadet_templates/#{template.id}", params: template_params.to_json, headers: headers

      expect(response).to have_http_status(:ok)
      expect(json["name"]).to eq("Closing Form")
      expect(template.reload.latest_values).to eq("buyer" => "Alex")
    end

    it "does not expose another user's template" do
      template = create(:cadet_template, user: other_user)

      put "/cadet_templates/#{template.id}", params: template_params.to_json, headers: headers

      expect(response).to have_http_status(:not_found)
      expect(template.reload.name).not_to eq("Closing Form")
    end
  end
end
