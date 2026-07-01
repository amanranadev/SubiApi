module RequestSpecHelper
  # Parse JSON response to ruby hash
  def json
    JSON.parse(response.body)
  end

  # Generate authorization headers with JWT token
  def auth_headers(user)
    token = user.generate_jwt
    [ { 'Authorization' => "Bearer #{token}" }, token ]
  end

  # Generate invalid authorization headers
  def invalid_auth_headers
    # Create a valid token format but with invalid signature
    payload = {
      sub: '999999',
      email: 'invalid@example.com',
      exp: 24.hours.from_now.to_i,
      jti: SecureRandom.uuid
    }
    token = JWT.encode(payload, 'wrong_secret')
    { 'Authorization' => "Bearer #{token}" }
  end

  # Generate expired token headers
  def expired_token_headers(user)
    payload = {
      sub: user.id.to_s,
      email: user.email,
      exp: 1.day.ago.to_i,
      jti: SecureRandom.uuid
    }
    token = JWT.encode(payload, JWT::Secret.key)
    { 'Authorization' => "Bearer #{token}" }
  end
end

RSpec.configure do |config|
  config.include RequestSpecHelper, type: :request
end
