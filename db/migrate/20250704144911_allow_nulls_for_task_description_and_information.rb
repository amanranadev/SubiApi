class AllowNullsForTaskDescriptionAndInformation < ActiveRecord::Migration[8.0]
  def change
    change_column_null :tasks, :description, true
    change_column_null :tasks, :information, true
  end
end
