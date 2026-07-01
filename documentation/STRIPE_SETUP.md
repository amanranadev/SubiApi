# Stripe Integration Setup Guide

This guide will help you set up Stripe integration for subscription management in your Rails application.

## Prerequisites

1. A Stripe account (sign up at https://stripe.com)
2. Your Stripe API keys
3. Stripe webhook endpoint configured

## Rails Credentials Setup (all environments)

Stripe secrets are read from the Rails credentials store for all environments. Use per-environment credentials so each env has its own keys.

**Development:**

```bash
EDITOR="code --wait" bin/rails credentials:edit -e development
```

**Production:**

```bash
EDITOR="code --wait" bin/rails credentials:edit -e production
```

**Test (required for CI and local Stripe-related tests):**

```bash
EDITOR="code --wait" bin/rails credentials:edit -e test
```

Add the `stripe` section with real values (no ERB; credentials store plain YAML):

```yaml
stripe:
  secret_key: sk_test_xxxx
  webhook_secret: whsec_xxxx
  premium_monthly_price_id: price_xxxx
  premium_yearly_price_id: price_xxxx
```

- **development**: use Stripe test keys (`sk_test_...`, `whsec_...`) and test price IDs.
- **production**: use Stripe live keys (`sk_live_...`) and live price IDs.
- **test**: use test keys or dummies; the test credentials file must include the `stripe` section (secret_key, webhook_secret) so CI and local tests can run Stripe-related specs.

The API uses **only** the credentials store for Stripe `secret_key` and `webhook_secret` (no ENV fallback). Publishable key is only needed on the frontend; set it via your frontend env (e.g. `VITE_STRIPE_PUBLISHABLE_KEY`).

### Waitlist and "No such setupintent"

The waitlist flow creates a Stripe SetupIntent on the backend and confirms it on the frontend with Stripe.js. **The frontend publishable key and backend secret key must be from the same Stripe account and mode.** If they differ (e.g. backend uses `sk_test_...` but frontend uses `pk_live_...`), Stripe returns "No such setupintent". For development use test keys for both: backend `stripe.secret_key` = `sk_test_...`, frontend `VITE_STRIPE_PUBLISHABLE_KEY` = `pk_test_...`. For production use live keys for both.

**If you see "No such setupintent: 'seti_...'"**: The SetupIntent was created in a different Stripe account than the one the frontend is using. Fix it by:

1. **Use one Stripe account** – In Stripe Dashboard, open **Developers → API keys** and note which account you’re in (the publishable key starts with `pk_test_` or `pk_live_` followed by an account identifier, e.g. `51R2EHTGlhJ8lVKKw`).
2. **Backend** – In Rails credentials for the env you’re running (e.g. development), set `stripe.secret_key` to the **Secret key** from that same account. Edit with: `EDITOR="code --wait" bin/rails credentials:edit -e development`.
3. **Frontend** – Set `VITE_STRIPE_PUBLISHABLE_KEY` (e.g. in Web `.env`) to the **Publishable key** from that same account.
4. Restart the Rails server and the Web dev server, then try a **new** waitlist signup (the previous SetupIntent belonged to the other account and cannot be reused).

## Optional: Environment Variables (price IDs only)

Stripe `secret_key` and `webhook_secret` are **not** read from ENV; they must be in credentials. Price IDs can fall back to ENV when the `stripe` credentials section is missing (e.g. in CI):

```bash
STRIPE_PREMIUM_MONTHLY_PRICE_ID=price_...
STRIPE_PREMIUM_YEARLY_PRICE_ID=price_...
```

For CI to run Stripe-related tests, ensure test credentials include the full `stripe` section (secret_key, webhook_secret, price IDs) and that the test credentials key is available (e.g. `config/credentials/test.key` or CI secret).

## Stripe Dashboard Setup

### 1. Get Your API Keys

1. Log into your Stripe Dashboard
2. Go to Developers > API keys
3. Copy your Publishable key and Secret key
4. Add the Secret key to Rails credentials for the relevant env (see above)

### 2. Create Subscription Products and Prices

1. Go to Products in your Stripe Dashboard
2. Create two products:
   - **Premium Monthly**: Monthly subscription
   - **Premium Yearly**: Yearly subscription
3. For each product, create a recurring price
4. Copy the Price IDs and add them to Rails credentials for the relevant env (see Rails Credentials Setup above)

### 3. Configure Webhooks

1. Go to Developers > Webhooks in your Stripe Dashboard
2. Click "Add endpoint"
3. Set the endpoint URL to: `https://your-domain.com/webhooks/stripe`
4. Select the following events:
   - `customer.subscription.created`
   - `customer.subscription.updated`
   - `customer.subscription.deleted`
   - `invoice.payment_succeeded`
   - `invoice.payment_failed`
5. Copy the webhook signing secret and add it to Rails credentials for the relevant env (see Rails Credentials Setup above)

## Database Setup

Ensure you have the subscription plans in your database:

```ruby
# Run in Rails console or create a seed file
SubscriptionPlan.find_or_create_by(name: "FREE", price: 0)
SubscriptionPlan.find_or_create_by(name: "PREMIUM_MONTHLY", price: 999) # $9.99
SubscriptionPlan.find_or_create_by(name: "PREMIUM_YEARLY", price: 9999) # $99.99
```

## Testing

Run the test suite to ensure everything is working:

```bash
bundle exec rspec spec/requests/subscriptions_spec.rb
bundle exec rspec spec/requests/webhooks_spec.rb
bundle exec rspec spec/services/stripe_service_spec.rb
```

## API Endpoints

The following endpoints are now available:

- `GET /subscriptions` - List all subscription plans and current plan
- `GET /subscriptions/current` - Get current subscription details
- `POST /subscriptions/create_checkout_session` - Create Stripe checkout session
- `GET /subscriptions/billing_portal` - Get billing portal URL
- `POST /subscriptions/cancel` - Cancel subscription
- `POST /webhooks/stripe` - Stripe webhook endpoint

## Usage Examples

### Creating a Checkout Session

```javascript
// Frontend JavaScript
fetch('/subscriptions/create_checkout_session', {
  method: 'POST',
  headers: {
    'Content-Type': 'application/json',
    'Authorization': `Bearer ${token}`
  },
  body: JSON.stringify({
    plan_name: 'PREMIUM_MONTHLY'
  })
})
.then(response => response.json())
.then(data => {
  // Redirect to Stripe Checkout
  window.location.href = data.url;
});
```

### Accessing Billing Portal

```javascript
fetch('/subscriptions/billing_portal', {
  headers: {
    'Authorization': `Bearer ${token}`
  }
})
.then(response => response.json())
.then(data => {
  window.location.href = data.url;
});
```

## Security Notes

1. Never commit your `.env` file to version control
2. Use different API keys for development and production
3. Always verify webhook signatures in production
4. Test webhooks using Stripe CLI in development

## Troubleshooting

### Common Issues

1. **Webhook signature verification fails**: Ensure your webhook secret is correct
2. **Price ID not found**: Verify the price IDs in your Stripe dashboard
3. **Customer creation fails**: Check your Stripe API key permissions
4. **Subscription not updating**: Verify webhook endpoint is accessible

### Testing with Stripe CLI

Install Stripe CLI and run:

```bash
stripe listen --forward-to localhost:3000/webhooks/stripe
```

This will provide a webhook secret for local testing.
