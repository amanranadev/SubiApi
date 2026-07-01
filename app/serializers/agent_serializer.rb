class AgentSerializer
  def initialize(agent)
    @agent = agent
  end

  def as_json
    {
      id: @agent.id,
      agent_name: @agent.agent_name,
      brokerage_name: @agent.brokerage_name,
      name_of_team: @agent.name_of_team,
      managing_broker_name: @agent.managing_broker_name,
      managing_broker_phone: @agent.managing_broker_phone,
      phone: @agent.phone,
      email: @agent.email,
      website: @agent.website,
      license: @agent.license,
      socials: @agent.socials,
      avatar_url: @agent.avatar_url,
      display_name: @agent.display_name,
      full_display_name: @agent.full_display_name,
      has_team: @agent.has_team?,
      has_managing_broker: @agent.has_managing_broker?,
      created_at: @agent.created_at,
      updated_at: @agent.updated_at,
      user: {
        id: @agent.user.id,
        email: @agent.user.email,
        name: @agent.user.name,
        user_type: @agent.user.user_type
      }
    }
  end
end
