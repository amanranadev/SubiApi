require "rails_helper"
require "swagger_helper"

RSpec.describe "Checklists", type: :request do
  let(:user) { create(:user) }
  let(:headers) { { "Accept" => "application/json" } }

  before do
    sign_in user
  end

  path "/checklists" do
    get("List Checklists") do
      tags "Checklists"
      description "Get all accessible checklists (global + user's + team's)"
      security [ { bearerAuth: [] } ]
      produces "application/json"

      response(200, "successful") do
        let(:Authorization) { auth_headers(user)[0]["Authorization"] }

        before do
          create(:checklist, user: user)
          create(:checklist, :global)
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data["data"].size).to eq(2)
          expect(data["success"]).to be true
        end
      end
    end

    post("Create Checklist") do
      tags "Checklists"
      description "Create a new checklist"
      security [ { bearerAuth: [] } ]
      consumes "application/json"
      produces "application/json"

      parameter name: :checklist, in: :body, schema: {
        type: :object,
        properties: {
          checklist: {
            type: :object,
            properties: {
              name: { type: :string },
              description: { type: :string },
              checklist_tasks_attributes: {
                type: :array,
                items: {
                  type: :object,
                  properties: {
                    name: { type: :string },
                    days_offset: { type: :integer },
                    priority: { type: :string },
                    position: { type: :integer }
                  }
                }
              }
            },
            required: [ "name" ]
          }
        }
      }

      response(201, "checklist created") do
        let(:Authorization) { auth_headers(user)[0]["Authorization"] }
        let(:checklist) do
          {
            checklist: {
              name: "Test Checklist",
              description: "A test checklist",
              checklist_tasks_attributes: [
                { name: "Task 1", days_offset: 5, priority: "HIGH", position: 0 },
                { name: "Task 2", days_offset: 10, priority: "MEDIUM", position: 1 }
              ]
            }
          }
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data["name"]).to eq("Test Checklist")
          expect(data["tasks"].size).to eq(2)
        end
      end

      response(422, "validation error") do
        let(:Authorization) { auth_headers(user)[0]["Authorization"] }
        let(:checklist) { { checklist: { name: "" } } }

        run_test!
      end
    end
  end

  path "/checklists/{id}" do
    parameter name: :id, in: :path, type: :string

    get("Show Checklist") do
      tags "Checklists"
      description "Get a checklist by ID"
      security [ { bearerAuth: [] } ]
      produces "application/json"

      response(200, "successful") do
        let(:Authorization) { auth_headers(user)[0]["Authorization"] }
        let(:checklist_record) { create(:checklist, :with_tasks, user: user) }
        let(:id) { checklist_record.id }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data["id"]).to eq(checklist_record.id)
          expect(data["tasks"]).to be_present
        end
      end
    end

    put("Update Checklist") do
      tags "Checklists"
      description "Update a checklist"
      security [ { bearerAuth: [] } ]
      consumes "application/json"
      produces "application/json"

      parameter name: :checklist, in: :body, schema: {
        type: :object,
        properties: {
          checklist: {
            type: :object,
            properties: {
              name: { type: :string },
              description: { type: :string }
            }
          }
        }
      }

      response(200, "checklist updated") do
        let(:Authorization) { auth_headers(user)[0]["Authorization"] }
        let(:checklist_record) { create(:checklist, user: user) }
        let(:id) { checklist_record.id }
        let(:checklist) { { checklist: { name: "Updated Name" } } }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data["name"]).to eq("Updated Name")
        end
      end
    end

    delete("Delete Checklist") do
      tags "Checklists"
      description "Delete a checklist"
      security [ { bearerAuth: [] } ]

      response(204, "checklist deleted") do
        let(:Authorization) { auth_headers(user)[0]["Authorization"] }
        let(:checklist_record) { create(:checklist, user: user) }
        let(:id) { checklist_record.id }

        run_test!
      end
    end
  end

  path "/checklists/{id}/duplicate" do
    parameter name: :id, in: :path, type: :string

    post("Duplicate Checklist") do
      tags "Checklists"
      description "Create a copy of an existing checklist"
      security [ { bearerAuth: [] } ]
      produces "application/json"

      response(201, "checklist duplicated") do
        let(:Authorization) { auth_headers(user)[0]["Authorization"] }
        let(:checklist_record) { create(:checklist, :with_tasks, user: user, name: "Original") }
        let(:id) { checklist_record.id }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data["name"]).to eq("Original (Copy)")
          expect(Checklist.count).to eq(2)
        end
      end
    end
  end
end
