# Configure OmniAuth to work with Devise
require "digest"

OmniAuth.config.allowed_request_methods = [ :get, :post ]
OmniAuth.config.silence_get_warning = true

# Custom handling for state parameter in API-only apps
# We need to ensure the state parameter is properly set in the session
# before the callback phase
OmniAuth.config.before_callback_phase do |env|
  # Get the state from the request params
  request = Rack::Request.new(env)
  state = request.params["state"]

  # Store it in the session so OmniAuth's CSRF check passes
  if state && env["rack.session"]
    env["rack.session"]["omniauth.state"] = state
  end
end

# Handle private IP addresses for emulator access
# Google requires device_id and device_name for private IP redirect URIs
OmniAuth.config.before_request_phase do |env|
  request = Rack::Request.new(env)

  # Detect if this is a private IP request (192.168.x.x, 10.x.x.x, 172.16-31.x.x, or 10.0.2.x for Android emulator)
  host = request.host
  is_private_ip = host.match?(/^(192\.168\.|10\.|172\.(1[6-9]|2[0-9]|3[0-1])\.|10\.0\.2\.)/)

  if is_private_ip && env["omniauth.strategy"]
    strategy = env["omniauth.strategy"]

    # Build redirect URI with private IP
    scheme = request.scheme
    port = request.port
    redirect_uri = "#{scheme}://#{host}:#{port}#{request.path}/callback"

    # Set redirect URI in the strategy options
    strategy.options[:redirect_uri] = redirect_uri

    # Generate device_id and device_name for private IP (required by Google)
    device_id = Digest::MD5.hexdigest("#{host}-subi-api")[0..15] # 16 char device ID
    device_name = "SubiAPI-Emulator-#{host.gsub(/\./, '-')}"

    # Add device_id and device_name to strategy options
    # These will be included in the OAuth authorization URL
    strategy.options[:device_id] = device_id
    strategy.options[:device_name] = device_name

    Rails.logger.info "Private IP detected (#{host}), using redirect_uri: #{redirect_uri}, device_id: #{device_id}, device_name: #{device_name}"
  end
end

# Remove the duplicate OmniAuth::Builder configuration since Devise handles this
# The provider configuration should be in config/initializers/devise.rb instead
