class ClientsController < ApplicationController
  load_and_authorize_resource

  # GET /clients
  def index
    render json: @clients
  end

  # GET /clients/:id
  def show
    render json: @client
  end

  # POST /clients
  def create
    @client.user = current_user
    @client.team = current_user.teams.first if current_user.teams.any?

    if @client.save
      render json: @client, status: :created
    else
      render json: { errors: @client.errors.full_messages }, status: :unprocessable_entity
    end
  end

  # PUT /clients/:id
  def update
    if @client.update(client_params)
      render json: @client
    else
      render json: { errors: @client.errors.full_messages }, status: :unprocessable_entity
    end
  end

  # DELETE /clients/:id
  def destroy
    @client.destroy
    head :no_content
  end

  private

  def client_params
    params.permit(:name, :address, :city, :email, :phone, :state, :zip_code)
  end
end
