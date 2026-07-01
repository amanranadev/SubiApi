class AgentsController < ApplicationController
  before_action :authenticate_user!
  before_action :set_agent, only: [ :show, :update, :destroy ]

  # GET /agents
  def index
    @agents = current_user.agent

    # Apply search if provided
    if params[:search].present?
      @agents = @agents&.search(params[:search])
    end

    if @agents
      render json: { agent: AgentSerializer.new(@agents).as_json }
    else
      render json: { error: "Agent profile not found" }, status: :not_found
    end
  end

  # GET /agents/:id
  def show
    render json: { agent: AgentSerializer.new(@agent).as_json }
  end

  # POST /agents
  def create
    # Check if user already has an agent profile
    if current_user.agent.present?
      return render json: { error: "User already has an agent profile" }, status: :unprocessable_entity
    end

    # Check if user type is appropriate for agent
    unless current_user.agent? || current_user.both?
      return render json: { error: "User type must be agent or both to create agent profile" }, status: :unprocessable_entity
    end

    @agent = current_user.build_agent(agent_params)

    if @agent.save
      render json: { agent: AgentSerializer.new(@agent).as_json }, status: :created
    else
      render json: { errors: @agent.errors.full_messages }, status: :unprocessable_entity
    end
  end

  # PUT /agents/:id
  def update
    if @agent.update(agent_params)
      render json: { agent: AgentSerializer.new(@agent).as_json }
    else
      render json: { errors: @agent.errors.full_messages }, status: :unprocessable_entity
    end
  end

  # DELETE /agents/:id
  def destroy
    @agent.destroy
    render json: { message: "Agent profile deleted successfully" }
  end

  private

  def set_agent
    @agent = current_user.agent
    unless @agent
      render json: { error: "Agent profile not found" }, status: :not_found
    end
  end

  def agent_params
    params.require(:agent).permit(
      :agent_name,
      :brokerage_name,
      :name_of_team,
      :managing_broker_name,
      :managing_broker_phone,
      :phone,
      :email,
      :website,
      :license,
      :socials,
      :avatar
    )
  end
end
