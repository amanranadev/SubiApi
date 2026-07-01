class TransactionCoordinatorsController < ApplicationController
  before_action :authenticate_user!
  before_action :set_transaction_coordinator, only: [ :show, :update, :destroy ]

  # GET /transaction_coordinators
  def index
    @transaction_coordinator = current_user.transaction_coordinator

    # Apply search if provided
    if params[:search].present?
      @transaction_coordinator = @transaction_coordinator&.search(params[:search])
    end

    if @transaction_coordinator
      render json: { transaction_coordinator: TransactionCoordinatorSerializer.new(@transaction_coordinator).as_json }
    else
      render json: { error: "Transaction coordinator profile not found" }, status: :not_found
    end
  end

  # GET /transaction_coordinators/:id
  def show
    render json: { transaction_coordinator: TransactionCoordinatorSerializer.new(@transaction_coordinator).as_json }
  end

  # POST /transaction_coordinators
  def create
    # Check if user already has a transaction coordinator profile
    if current_user.transaction_coordinator.present?
      return render json: { error: "User already has a transaction coordinator profile" }, status: :unprocessable_entity
    end

    # Check if user type is appropriate for transaction coordinator
    unless current_user.transaction_coordinator? || current_user.both?
      return render json: { error: "User type must be transaction_coordinator or both to create transaction coordinator profile" }, status: :unprocessable_entity
    end

    @transaction_coordinator = current_user.build_transaction_coordinator(transaction_coordinator_params)

    if @transaction_coordinator.save
      render json: { transaction_coordinator: TransactionCoordinatorSerializer.new(@transaction_coordinator).as_json }, status: :created
    else
      render json: { errors: @transaction_coordinator.errors.full_messages }, status: :unprocessable_entity
    end
  end

  # PUT /transaction_coordinators/:id
  def update
    if @transaction_coordinator.update(transaction_coordinator_params)
      render json: { transaction_coordinator: TransactionCoordinatorSerializer.new(@transaction_coordinator).as_json }
    else
      render json: { errors: @transaction_coordinator.errors.full_messages }, status: :unprocessable_entity
    end
  end

  # DELETE /transaction_coordinators/:id
  def destroy
    @transaction_coordinator.destroy
    render json: { message: "Transaction coordinator profile deleted successfully" }
  end

  private

  def set_transaction_coordinator
    @transaction_coordinator = current_user.transaction_coordinator
    unless @transaction_coordinator
      render json: { error: "Transaction coordinator profile not found" }, status: :not_found
    end
  end

  def transaction_coordinator_params
    params.require(:transaction_coordinator).permit(
      :company_name,
      :name_of_individual,
      :what_counties_serve,
      :phone,
      :email,
      :website,
      :license,
      :socials,
      :avatar
    )
  end
end
