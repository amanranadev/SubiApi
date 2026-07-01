# frozen_string_literal: true

Rswag::Api.configure do |c|
  # Specify a root folder where Swagger JSON files are located
  # This is used by the middleware to serve files from the swagger folder
  c.openapi_root = Rails.root.join("swagger").to_s

  # Inject a lambda function to alter the returned Swagger prior to serialization
  # Accepts a version (String) and parsed swagger (Hash) and returns a parsed swagger (Hash)
  c.swagger_filter = lambda do |swagger, env|
    swagger
  end
end
