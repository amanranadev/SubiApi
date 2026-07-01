require 'rails_helper'
require 'swagger_helper'

RSpec.describe 'Auth Signup', type: :request do
  path '/auth/signup' do
    post('User Signup') do
      tags 'Authentication'
      description 'Create a new user account and return a JWT token'
      consumes 'application/json'
      produces 'application/json'

      parameter name: :user_data, in: :body, schema: {
        '$ref' => '#/components/schemas/AuthSignupRequest'
      }

      response(201, 'successful signup') do
        schema '$ref' => '#/components/schemas/AuthSignupResponse'

        before(:all) do
          SubscriptionPlan.find_or_create_by(name: SubscriptionPlan::FREE)
        end

        let(:user_data) do
          {
            email: 'test@example.com',
            password: 'password123',
            name: 'Test',
            lastName: 'User',
            nickname: 'testuser',
            picture: 'https://example.com/avatar.jpg'
          }
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['token']).not_to be_nil
          expect(data['user']['email']).to eq('test@example.com')
          expect(data['user']['name']).to eq('Test')
        end
      end

      response(422, 'validation errors') do
        schema '$ref' => '#/components/schemas/ValidationErrorResponse'

        let(:user_data) do
          {
            email: 'invalid-email',
            password: 'short',
            name: '',
            lastName: ''
          }
        end

        run_test!
      end
    end
  end

  describe 'POST /auth/signup' do
    # Ensure the free subscription plan exists
    before(:all) do
      SubscriptionPlan.find_or_create_by(name: SubscriptionPlan::FREE)
    end

    let(:valid_attributes) do
      {
        email: 'test@example.com',
        password: 'password123',
        name: 'Test',
        lastName: 'User',
        nickname: 'testuser',
        picture: 'https://example.com/avatar.jpg'
      }
    end
    let(:invalid_attributes) do
      {
        email: 'invalid-email',
        password: 'short',
        name: '',
        lastName: '',
        nickname: '',
        picture: ''
      }
    end
    context 'with duplicate email' do
      let(:existing_user) { create(:user, email: 'existing@example.com') }
      let(:duplicate_email_attributes) do
        {
          email: 'existing@example.com',
          password: 'password123',
          name: 'Another',
          lastName: 'User',
          nickname: 'anotheruser',
          picture: 'https://example.com/avatar2.jpg'
        }
      end

      before do
        existing_user # Create the user
        post '/auth/signup', params: duplicate_email_attributes
      end

      it 'returns status code 422' do
        expect(response).to have_http_status(422)
      end

      it 'returns an error message about email uniqueness' do
        expect(json['errors']).to include(/Email has already been taken/)
      end
    end

    context 'with valid attributes' do
      before { post '/auth/signup', params: valid_attributes }

      it 'returns status code 201' do
        expect(response).to have_http_status(201)
      end

      it 'creates a new user' do
        expect(User.find_by(email: valid_attributes[:email])).not_to be_nil
      end

      it 'returns a JWT token' do
        expect(json['token']).not_to be_nil
      end

      it 'creates a Stripe customer and sets the customer ID on the user' do
        user = User.find_by(email: valid_attributes[:email])
        expect(user.stripe_customer_id).to match(/^cus_test\d+$/)
        expect(user.has_stripe_customer?).to be true
      end

      it 'returns user information' do
         expect(json['user']['email']).to eq(valid_attributes[:email])
        expect(json['user']['name']).to eq(valid_attributes[:name])
        expect(json['user']['lastName']).to eq(valid_attributes[:lastName])
        expect(json['user']['nickname']).to eq(valid_attributes[:nickname])
        expect(json['user']['picture']).to eq(valid_attributes[:picture])
        expect(json['user']['subscription']).to eq(SubscriptionPlan::FREE)
        expect(json['user']['onboardingCompleted']).to eq(false)
        expect(json['user']['startedOnboarding']).to eq(false)
        expect(json['user']['teams']).to be_an(Array)
        expect(json['user']['teams'].length).to eq(1)
        user = User.find_by(email: valid_attributes[:email])
        user.teams.each do |team|
          expect(json['user']['teams']).to include({ "id" => team.id, "name" => team.name, "logo" => team.logo_url })
        end
      end

      it 'attempts to create a Stripe customer' do
        # Use a different email to avoid conflicts
        different_attributes = valid_attributes.merge(email: 'different@example.com')
        expect(Stripe::Customer).to receive(:create).once
        post '/auth/signup', params: different_attributes
      end

      it 'continues signup process even if Stripe customer creation fails' do
        # Use a different email to avoid conflicts
        different_attributes = valid_attributes.merge(email: 'stripe_fail@example.com')

        # Override the global mock for this specific test
        allow(Stripe::Customer).to receive(:create).and_raise(
          Stripe::StripeError.new('Stripe service unavailable')
        )

        post '/auth/signup', params: different_attributes

        expect(response).to have_http_status(201)
        user = User.find_by(email: different_attributes[:email])
        expect(user).not_to be_nil
        expect(user.stripe_customer_id).to be_nil
        expect(user.has_stripe_customer?).to be false
      end
    end

    context 'with invalid attributes' do
      before { post '/auth/signup', params: invalid_attributes }

      it 'returns status code 422' do
        expect(response).to have_http_status(422)
      end

      it 'returns validation errors' do
        expect(json['errors']).not_to be_empty
      end
    end

    context 'with invitation_id' do
      let(:invitation_id) { 'some-invitation-id' }
      before { post '/auth/signup', params: valid_attributes.merge(invitation_id: invitation_id) }

      it 'returns status code 201' do
        expect(response).to have_http_status(201)
      end

      it 'creates a new user' do
        expect(User.find_by(email: valid_attributes[:email])).not_to be_nil
      end

      it 'creates a Stripe customer and sets the customer ID on the user' do
        user = User.find_by(email: valid_attributes[:email])
        expect(user.stripe_customer_id).to match(/^cus_test\d+$/)
        expect(user.has_stripe_customer?).to be true
      end

      it 'does not create a team for the user' do
        user = User.find_by(email: valid_attributes[:email])
        expect(user.teams).to be_empty
      end

      it 'returns user information with empty teams array' do
        expect(json['user']['email']).to eq(valid_attributes[:email])
        expect(json['user']['teams']).to be_an(Array)
        expect(json['user']['teams']).to be_empty
      end
    end
  end
end
