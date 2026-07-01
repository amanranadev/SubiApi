class AllowNullableFieldsForUsers < ActiveRecord::Migration[8.0]
  def change
    change_column_null :users, :last_name, true
    change_column_null :users, :nickname, true
    change_column_null :users, :picture, true
    change_column_null :users, :subscription_plan_id, true
  end
end
