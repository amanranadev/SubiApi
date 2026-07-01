require 'rails_helper'

RSpec.describe Task, type: :model do
  describe 'associations' do
    it { should have_and_belong_to_many(:parent_transactions).class_name('Transaction').join_table('tasks_transactions') }
    it { should have_many(:transaction_tasks) }
  end

  describe 'validations' do
    it { should validate_presence_of(:name) }
  end

  describe 'enums' do
    it { should define_enum_for(:transaction_task_type).with_values(TASK: 0, FORM: 1) }
    it { should define_enum_for(:listing_type).with_values(RESIDENTIAL: 0, VACANT_LAND: 1, MANUFACTURED_HOME_LEASED_LAND: 2, CONDOMINIUM: 3, MULTIFAMILY: 4, COMMERCIAL: 5) }
  end

  describe 'factory' do
    it 'has a valid factory' do
      expect(build(:task)).to be_valid
    end
  end
end
