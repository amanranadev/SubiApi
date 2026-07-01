class UserEmailsController < ApplicationController
  before_action :authenticate_user
  load_and_authorize_resource :user_email

  # GET /users/:user_id/emails
  def index
     render :index, formats: :json
  end

  # POST /users/:user_id/emails
  def create
    # @user_email is initialized by CanCanCan
    @user_email.assign_attributes(user_email_params)

    if @user_email.save
      render :create, formats: :json, status: :created
    else
      render json: { errors: @user_email.errors.full_messages }, status: :unprocessable_entity
    end
  rescue ActiveRecord::RecordNotUnique => e
    render json: { errors: [ "Email has already been taken" ] }, status: :unprocessable_entity
  end

  # PUT /users/:user_id/emails/:id/promote
  def promote
    # Update the user's primary email
    if current_user.update(email: @user_email.email)
      @user = current_user
      render :promote, formats: :json
    else
      render json: { errors: current_user.errors.full_messages }, status: :unprocessable_entity
    end
  end

  # GET /user-emails/:id
  def show
    render :show, formats: :json
  end

  # DELETE /user_emails/:id
  def destroy
    # CanCanCan will handle authorization
    @user_email.destroy
    head :no_content
  end

  private
  def user_email_params
    # Handle both direct and nested parameters
    permitted_params = if params[:user_email].present?
      params.require(:user_email).permit(:email)
    else
      params.permit(:email)
    end

    permitted_params.merge(user: current_user)
  end
end
