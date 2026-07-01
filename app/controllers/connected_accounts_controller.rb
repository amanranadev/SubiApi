class ConnectedAccountsController < ApplicationController
  load_and_authorize_resource param_method: :connected_account_params

  # GET /users/:user_id/connected_accounts
  def index
    render :index, formats: :json
  end

  # GET /connected_accounts/:id
  def show
    render :show, formats: :json
  end

  # DELETE /connected_accounts/:id
  def destroy
    # CanCanCan will handle authorization
    @connected_account.destroy
    head :no_content
  end

  private

  def connected_account_params
    params.permit(:provider, :uid).merge(user: current_user)
  end
end
