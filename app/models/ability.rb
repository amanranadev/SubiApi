# frozen_string_literal: true

class Ability
  include CanCan::Ability

  def initialize(user)
    return unless user

    # Superadmin can do everything
    if user.is_superadmin?
      can :manage, :all
      return
    end

    # user can manage their own user
    can [ :read, :update ], User, id: user.id
    # Users can update their own onboarding status
    can :update_onboarding, User, id: user.id
    # Users cannot index all users or create/destroy users
    cannot [ :index, :create, :destroy ], User
    can :manage, Transaction, user_id: user.id
    can :manage, TransactionTask, parent_transaction: { user_id: user.id }
    can :manage, Comment, transaction_task: { parent_transaction: { user_id: user.id } }
    can :manage, UserEmail, user_id: user.id
    can :manage, UserPhoneNumber, user_id: user.id
    can :manage, ConnectedAccount, user_id: user.id
    can :manage, UserUpload, user_id: user.id
    can :manage, Client, user_id: user.id
    can :manage, CadetTemplate, user_id: user.id

    # Team managers and owners can manage transactions for their teams
    team_ids = user.team_users.where(role: [ :manager, :owner ]).pluck(:team_id)
    can :manage, Transaction, team_id: team_ids
    can :manage, Client, team_id: team_ids

    # Team managers and owners can manage transactions for users on their team (for backward compatibility)
    user.team_users.where(role: [ :manager, :owner ]).each do |team_user|
      team_user_ids = team_user.team.users.pluck(:id)
      can :manage, Transaction, user_id: team_user_ids
      can :manage, UserUpload, user_id: team_user_ids
      can :manage, Client, user_id: team_user_ids
    end

    # Team managers and owners can manage transaction tasks for their teams
    can :manage, TransactionTask, parent_transaction: { team_id: team_ids }
    can :manage, Comment, transaction_task: { parent_transaction: { team_id: team_ids } }

    # Users can manage tasks that belong to transactions they own
    can :manage, Task, parent_transactions: { user_id: user.id }

    # Team managers and owners can manage tasks for transactions in their teams
    can :manage, Task, parent_transactions: { team_id: team_ids }

    # Team managers and owners can manage tasks for transactions owned by users on their team (for backward compatibility)
    user.team_users.where(role: [ :manager, :owner ]).each do |team_user|
      team_user_ids = team_user.team.users.pluck(:id)
      can :manage, Task, parent_transactions: { user_id: team_user_ids }
    end

    # Allow authenticated users to manage standalone form tasks (tasks without parent transactions)
    can :manage, Task, transaction_task_type: :FORM

    # Users can read teams they are a member of
    can :read, Team, id: user.teams.pluck(:id)

    # Users can read team invitations for teams they are a member of
    can :read, TeamInvitation, team_id: user.teams.pluck(:id)

    # Only team managers and owners can invite users to their teams
    can :invite, Team, id: team_ids

    # Only team managers and owners can update teams
    can :manage, Team, id: team_ids

    # Team managers and owners can manage team users for their teams
    can :manage, TeamUser, team_id: team_ids

    # Team invitation permissions
    # Users can only view, accept, and reject invitations sent to their email
    can [ :read, :accept, :reject ], TeamInvitation, email: user.email, status: :pending

    # Team managers and owners can manage invitations for their teams
    can :manage, TeamInvitation, team_id: team_ids

    # Checklist permissions
    # Everyone can read global checklists
    can :read, Checklist, is_global: true

    # Users can manage their own checklists
    can :manage, Checklist, user_id: user.id

    # Team managers and owners can manage team checklists
    can :manage, Checklist, team_id: team_ids

    # Users can read checklists from their teams
    can :read, Checklist, team_id: user.teams.pluck(:id)

    # ChecklistTask permissions follow the parent checklist
    can :manage, ChecklistTask, checklist: { user_id: user.id }
    can :manage, ChecklistTask, checklist: { team_id: team_ids }
    can :read, ChecklistTask, checklist: { is_global: true }
    can :read, ChecklistTask, checklist: { team_id: user.teams.pluck(:id) }
  end
end
