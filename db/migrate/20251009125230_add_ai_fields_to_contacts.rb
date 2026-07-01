class AddAiFieldsToContacts < ActiveRecord::Migration[8.0]
  def change
    add_column :contacts, :ai_confidence, :decimal, precision: 3, scale: 2
    add_column :contacts, :ai_reasoning, :text
  end
end
