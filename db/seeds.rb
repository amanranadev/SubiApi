# This file contains all the record creation needed to seed the database with its default values.
# The data can be loaded with the bin/rails db:seed command (or created alongside the database with db:setup).

# Clear existing data
puts "Clearing existing data..."
# Delete join table records first to avoid foreign key constraint violations
ActiveRecord::Base.connection.execute("DELETE FROM tasks_transactions") if ActiveRecord::Base.connection.table_exists?('tasks_transactions')
UserUpload.delete_all
TransactionTask.delete_all
Transaction.delete_all
Task.delete_all
Client.delete_all
UserEmail.delete_all
TeamUser.delete_all
User.delete_all


# Ensure all subscription plans exist
puts "Creating subscription plans..."
SubscriptionPlan.where(name: 'FREE').first_or_create
SubscriptionPlan.where(name: 'PREMIUM_MONTHLY').first_or_create
SubscriptionPlan.where(name: 'PREMIUM_YEARLY').first_or_create

# ListingType has been converted to an enum in Task and Transaction models
# No need to create ListingType records anymore

# Create an admin user
puts "Creating admin user..."
admin = User.create!(
  email: 'admin@subi.example',
  password: 'password123',
  name: 'Admin',
  last_name: 'User',
  nickname: 'Admin',
  picture: 'https://via.placeholder.com/150',
  subscription_plan: SubscriptionPlan.find_by(name: 'PREMIUM_YEARLY'),
  onboarding_completed: true,
  started_onboarding: true
)

# Create some sample tasks
puts "Creating sample tasks..."
# Forms for residential listings
form1 = Task.create!(
  name: 'Residential Purchase Agreement',
  description: 'Standard agreement for purchasing residential property',
  information: 'Fill out all required fields including buyer and seller information, property details, and purchase price.',
  link: 'https://example.com/residential-purchase-agreement',
  transaction_task_type: :FORM,
  listing_type: :RESIDENTIAL,
  due_date: 7
)

form2 = Task.create!(
  name: 'Property Disclosure Statement',
  description: 'Seller disclosure of property condition',
  information: 'Seller must disclose all known issues with the property.',
  link: 'https://example.com/property-disclosure',
  transaction_task_type: :FORM,
  listing_type: :RESIDENTIAL,
  due_date: 5
)

# Tasks for transactions
Task.create!(
  name: 'Home Inspection',
  description: 'Schedule and complete a home inspection',
  information: 'Hire a licensed home inspector to evaluate the property condition.',
  transaction_task_type: :TASK,
  due_date: 10
)

Task.create!(
  name: 'Secure Financing',
  description: 'Finalize mortgage approval',
  information: 'Submit all required documents to lender and follow up until final approval.',
  transaction_task_type: :TASK,
  due_date: 14
)

# Create sample clients
puts "Creating sample clients..."
client1 = Client.create!(
  name: 'John Smith',
  address: '123 Main St',
  city: 'Seattle',
  email: 'john.smith@example.com',
  phone: '(206) 555-1234',
  state: 'WA',
  zip_code: '98101',
  user: admin
)

client2 = Client.create!(
  name: 'Jane Doe',
  address: '456 Pine Ave',
  city: 'Portland',
  email: 'jane.doe@example.com',
  phone: '(503) 555-6789',
  state: 'OR',
  zip_code: '97201',
  user: admin
)

client3 = Client.create!(
  name: 'Robert Johnson',
  address: '789 Oak Street',
  city: 'Tacoma',
  email: 'robert.johnson@example.com',
  phone: '(253) 555-4321',
  state: 'WA',
  zip_code: '98402',
  user: admin
)

client4 = Client.create!(
  name: 'Emily Davis',
  address: '321 Elm Drive',
  city: 'Bellevue',
  email: 'emily.davis@example.com',
  phone: '(425) 555-9876',
  state: 'WA',
  zip_code: '98004',
  user: admin
)

# Create pending user uploads for pagination testing
# These uploads have intentionally missing/invalid data to test form validation
puts "Creating pending user uploads for pagination testing..."
addresses = [
  '123 Oak Street, San Francisco, CA 94102',
  '456 Pine Avenue, Los Angeles, CA 90001',
  '789 Maple Drive, San Diego, CA 92101',
  '321 Elm Boulevard, Sacramento, CA 95814',
  '654 Cedar Lane, San Jose, CA 95110',
  '987 Birch Court, Oakland, CA 94601',
  '147 Willow Way, Fresno, CA 93650',
  '258 Spruce Street, Long Beach, CA 90802',
  '369 Ash Avenue, Bakersfield, CA 93301',
  '741 Redwood Road, Anaheim, CA 92801'
]

property_types = %w[RESIDENTIAL COMMERCIAL VACANT_LAND MULTI_FAMILY]

# Define different validation scenarios for testing
# Each scenario has a specific field missing to trigger validation errors
validation_scenarios = [
  { name: 'missing_amount', missing: 'amount' },
  { name: 'missing_address', missing: 'address' },
  { name: 'missing_close_date', missing: 'closeDate' },
  { name: 'missing_pend_date', missing: 'pendDate' },
  { name: 'missing_buyers', missing: 'buyers' },
  { name: 'missing_sellers', missing: 'sellers' },
  { name: 'missing_property_type', missing: 'psaType' },
  { name: 'missing_multiple', missing: 'multiple' },  # Missing amount + address
  { name: 'empty_amount', missing: 'empty_amount' },  # Amount is 0
  { name: 'valid', missing: nil }  # Fully valid for comparison
]

# Get a sample PDF file to attach to uploads
sample_pdf_path = Rails.root.join('ai-files', '1918_Hideaway_Pl_-_191820Hideaway20Offer.pdf')

# Helper to build ai_processing_result with optional missing fields
def build_ai_result(i, addresses, property_types, scenario)
  base_result = {
    'address' => addresses[i % addresses.length],
    'psaType' => property_types[i % property_types.length],
    'amount' => rand(200_000..2_000_000),
    'pendDate' => (Date.today + rand(5..30).days).strftime('%m-%d-%Y'),
    'closeDate' => (Date.today + rand(45..90).days).strftime('%m-%d-%Y'),
    'earnestMoney' => { 'value' => rand(5000..50000) },
    'county' => %w[ King Pierce Snohomish Chelan ][i % 4],
    'parcelNumber' => format('%016d', rand(10**15..10**16 - 1)),
    'titleCo' => [ 'Pioneer Title', 'First American', 'Chicago Title', 'Fidelity National' ][i % 4],
    'escrowOfficer' => [ 'John Smith', 'Jane Doe', 'Bob Wilson', 'Alice Johnson' ][i % 4],
    'buyersandsellers' => [ {
      'buyers' => [
        { 'firstName' => 'Buyer', 'lastName' => "#{i + 1}A" },
        { 'firstName' => 'Buyer', 'lastName' => "#{i + 1}B" }
      ],
      'sellers' => [
        { 'firstName' => 'Seller', 'lastName' => "#{i + 1}A" }
      ]
    } ]
  }

  # Apply the missing field scenario
  case scenario[:missing]
  when 'amount'
    base_result.delete('amount')
  when 'address'
    base_result.delete('address')
  when 'closeDate'
    base_result.delete('closeDate')
  when 'pendDate'
    base_result.delete('pendDate')
  when 'buyers'
    base_result['buyersandsellers'] = [ { 'buyers' => [], 'sellers' => base_result['buyersandsellers'][0]['sellers'] } ]
  when 'sellers'
    base_result['buyersandsellers'] = [ { 'buyers' => base_result['buyersandsellers'][0]['buyers'], 'sellers' => [] } ]
  when 'psaType'
    base_result.delete('psaType')
  when 'multiple'
    base_result.delete('amount')
    base_result.delete('address')
  when 'empty_amount'
    base_result['amount'] = 0
    # 'valid' or nil - keep all fields
  end

  base_result
end

if File.exist?(sample_pdf_path)
  50.times do |i|
    # Cycle through validation scenarios (10 scenarios, so each repeats 5 times)
    scenario = validation_scenarios[i % validation_scenarios.length]

    upload = UserUpload.create!(
      user_id: admin.id,
      ai_processing_status: :completed,
      extraction_status: :extracted,
      related_transaction_id: nil,
      ai_processing_result: build_ai_result(i, addresses, property_types, scenario),
      ai_processing_cached_at: Time.current - i.hours,
      extraction_cached_at: Time.current - i.hours,
      created_at: Time.current - i.hours
    )

    # Attach the sample PDF file using local disk to avoid S3 SSL issues during seeding
    # The file will be stored in storage/ directory
    upload.file.attach(
      io: File.open(sample_pdf_path),
      filename: "sample_psa_#{i + 1}_#{scenario[:name]}.pdf",
      content_type: 'application/pdf',
      service_name: :local
    )
  end
  puts "Created #{UserUpload.count} uploads with various validation scenarios"
  puts "Scenarios: #{validation_scenarios.map { |s| s[:name] }.join(', ')}"
else
  puts "Warning: Sample PDF not found at #{sample_pdf_path}"
  puts "Creating uploads without attached files..."
  50.times do |i|
    scenario = validation_scenarios[i % validation_scenarios.length]

    UserUpload.create!(
      user_id: admin.id,
      ai_processing_status: :completed,
      extraction_status: :extracted,
      related_transaction_id: nil,
      ai_processing_result: build_ai_result(i, addresses, property_types, scenario),
      ai_processing_cached_at: Time.current - i.hours,
      extraction_cached_at: Time.current - i.hours,
      created_at: Time.current - i.hours
    )
  end
  puts "Created #{UserUpload.count} uploads with various validation scenarios (no files attached)"
end

# Create multiple sample transactions for the admin user
puts "Creating sample transactions..."

# Transaction 1: Residential PSA with many tasks
transaction1 = Transaction.create!(
  amount: 500000.00,
  description: 'Residential home purchase in Seattle',
  date: Time.current,
  address: '789 Maple Blvd, Seattle, WA 98101',
  agent_name: 'Alice Agent',
  agent_email: 'alice@realtor.example',
  agent_phone: '(206) 555-8765',
  city_state: 'Seattle, WA',
  close_date: 30.days.from_now,
  listing_price: 525000.00,
  transaction_category: :PSA,
  psa_type: :RESIDENTIAL,
  listing_type: :RESIDENTIAL,
  user: admin,
  representing: [ 'BUYER' ]
)

# Transaction 2: Commercial PSA
transaction2 = Transaction.create!(
  amount: 1250000.00,
  description: 'Commercial property acquisition',
  date: Time.current,
  address: '1500 Business Park Dr, Bellevue, WA 98004',
  agent_name: 'Bob Broker',
  agent_email: 'bob@commercial.example',
  agent_phone: '(425) 555-2222',
  city_state: 'Bellevue, WA',
  close_date: 45.days.from_now,
  listing_price: 1300000.00,
  transaction_category: :PSA,
  psa_type: :COMMERCIAL,
  listing_type: :COMMERCIAL,
  user: admin,
  representing: [ 'BUYER', 'SELLER' ]
)

# Transaction 3: Residential Listing
transaction3 = Transaction.create!(
  amount: 675000.00,
  description: 'Luxury home listing in Portland',
  date: Time.current,
  address: '2200 Hillside Ave, Portland, OR 97201',
  agent_name: 'Carol Closer',
  agent_email: 'carol@listings.example',
  agent_phone: '(503) 555-3333',
  city_state: 'Portland, OR',
  close_date: 60.days.from_now,
  listing_price: 699000.00,
  transaction_category: :LISTING,
  listing_type: :RESIDENTIAL,
  user: admin,
  representing: [ 'SELLER' ]
)

# Transaction 4: Vacant Land PSA
transaction4 = Transaction.create!(
  amount: 350000.00,
  description: 'Vacant land purchase',
  date: Time.current,
  address: '5000 Rural Route 12, Tacoma, WA 98402',
  agent_name: 'David Deal',
  agent_email: 'david@land.example',
  agent_phone: '(253) 555-4444',
  city_state: 'Tacoma, WA',
  close_date: 90.days.from_now,
  listing_price: 375000.00,
  transaction_category: :PSA,
  psa_type: :VACANT_LAND,
  listing_type: :VACANT_LAND,
  user: admin,
  representing: [ 'BUYER' ]
)

# Create transaction tasks for transaction 1 (20 tasks to test pagination)
puts "Creating transaction tasks for Transaction 1..."
task_names = [
  { name: 'Purchase Agreement Review', type: :FORM, days: 3 },
  { name: 'Property Disclosure Statement', type: :FORM, days: 5 },
  { name: 'Home Inspection', type: :TASK, days: 10 },
  { name: 'Secure Financing', type: :TASK, days: 14 },
  { name: 'Title Search', type: :TASK, days: 7 },
  { name: 'Appraisal Scheduling', type: :TASK, days: 12 },
  { name: 'HOA Documents Review', type: :FORM, days: 8 },
  { name: 'Pest Inspection', type: :TASK, days: 11 },
  { name: 'Final Walkthrough', type: :TASK, days: 28 },
  { name: 'Insurance Quotes', type: :TASK, days: 15 },
  { name: 'Earnest Money Deposit', type: :TASK, days: 2 },
  { name: 'Loan Application', type: :FORM, days: 6 },
  { name: 'Survey Review', type: :TASK, days: 13 },
  { name: 'Contingency Removal', type: :FORM, days: 17 },
  { name: 'Closing Disclosure Review', type: :FORM, days: 25 },
  { name: 'Wire Transfer Setup', type: :TASK, days: 27 },
  { name: 'Utility Transfer', type: :TASK, days: 26 },
  { name: 'Moving Company Booking', type: :TASK, days: 20 },
  { name: 'Address Change Notifications', type: :TASK, days: 24 },
  { name: 'Final Closing Documents', type: :FORM, days: 29 }
]

task_names.each do |task_info|
  transaction1.transaction_tasks.create!(
    name: task_info[:name],
    description: "Complete #{task_info[:name]} for the transaction",
    information: "Important step in the home buying process",
    due_date: task_info[:days].days.from_now,
    transaction_task_type: task_info[:type]
  )
end

# Create transaction tasks for transaction 2 (15 tasks)
puts "Creating transaction tasks for Transaction 2..."
commercial_tasks = [
  { name: 'Commercial Purchase Agreement', type: :FORM, days: 5 },
  { name: 'Environmental Assessment', type: :TASK, days: 15 },
  { name: 'Zoning Verification', type: :TASK, days: 10 },
  { name: 'Commercial Inspection', type: :TASK, days: 12 },
  { name: 'Lease Review', type: :FORM, days: 8 },
  { name: 'Financial Statements Analysis', type: :TASK, days: 7 },
  { name: 'Title Insurance', type: :TASK, days: 14 },
  { name: 'Commercial Appraisal', type: :TASK, days: 18 },
  { name: 'Tenant Estoppel Certificates', type: :FORM, days: 20 },
  { name: 'Building Code Compliance', type: :TASK, days: 16 },
  { name: 'ADA Compliance Review', type: :TASK, days: 17 },
  { name: 'Commercial Loan Approval', type: :FORM, days: 25 },
  { name: 'Operating Agreement Review', type: :FORM, days: 22 },
  { name: 'Final Due Diligence', type: :TASK, days: 40 },
  { name: 'Closing Preparation', type: :TASK, days: 43 }
]

commercial_tasks.each do |task_info|
  transaction2.transaction_tasks.create!(
    name: task_info[:name],
    description: "Complete #{task_info[:name]} for commercial property",
    information: "Critical commercial real estate step",
    due_date: task_info[:days].days.from_now,
    transaction_task_type: task_info[:type]
  )
end

# Create transaction tasks for transaction 3 (18 tasks)
puts "Creating transaction tasks for Transaction 3..."
listing_tasks = [
  { name: 'Listing Agreement', type: :FORM, days: 1 },
  { name: 'Property Photos', type: :TASK, days: 3 },
  { name: 'MLS Listing Creation', type: :TASK, days: 4 },
  { name: 'Virtual Tour Setup', type: :TASK, days: 5 },
  { name: 'Open House Scheduling', type: :TASK, days: 7 },
  { name: 'Seller Disclosure Form', type: :FORM, days: 2 },
  { name: 'Pre-listing Inspection', type: :TASK, days: 6 },
  { name: 'Home Staging', type: :TASK, days: 8 },
  { name: 'Marketing Materials', type: :TASK, days: 9 },
  { name: 'Price Analysis', type: :TASK, days: 2 },
  { name: 'Offer Review Process', type: :TASK, days: 15 },
  { name: 'Buyer Pre-approval Verification', type: :TASK, days: 16 },
  { name: 'Counteroffer Preparation', type: :FORM, days: 17 },
  { name: 'Accepted Offer Processing', type: :TASK, days: 18 },
  { name: 'Buyer Inspection Coordination', type: :TASK, days: 25 },
  { name: 'Repair Negotiations', type: :TASK, days: 30 },
  { name: 'Appraisal Coordination', type: :TASK, days: 35 },
  { name: 'Closing Coordination', type: :TASK, days: 58 }
]

listing_tasks.each do |task_info|
  transaction3.transaction_tasks.create!(
    name: task_info[:name],
    description: "Complete #{task_info[:name]} for listing",
    information: "Essential listing process step",
    due_date: task_info[:days].days.from_now,
    transaction_task_type: task_info[:type]
  )
end

# Create transaction tasks for transaction 4 (12 tasks)
puts "Creating transaction tasks for Transaction 4..."
land_tasks = [
  { name: 'Land Purchase Agreement', type: :FORM, days: 4 },
  { name: 'Soil Testing', type: :TASK, days: 15 },
  { name: 'Percolation Test', type: :TASK, days: 16 },
  { name: 'Survey and Boundary Verification', type: :TASK, days: 12 },
  { name: 'Zoning and Land Use Review', type: :TASK, days: 10 },
  { name: 'Wetlands Determination', type: :TASK, days: 20 },
  { name: 'Access Rights Verification', type: :TASK, days: 14 },
  { name: 'Utility Availability Check', type: :TASK, days: 18 },
  { name: 'Mineral Rights Review', type: :FORM, days: 22 },
  { name: 'Environmental Site Assessment', type: :TASK, days: 25 },
  { name: 'Title Examination', type: :TASK, days: 30 },
  { name: 'Closing Documents', type: :FORM, days: 88 }
]

land_tasks.each do |task_info|
  transaction4.transaction_tasks.create!(
    name: task_info[:name],
    description: "Complete #{task_info[:name]} for land purchase",
    information: "Important land acquisition step",
    due_date: task_info[:days].days.from_now,
    transaction_task_type: task_info[:type]
  )
end

# Mark some tasks as completed for variety
puts "Marking some tasks as completed..."
[ transaction1, transaction2, transaction3, transaction4 ].each do |transaction|
  transaction.transaction_tasks.limit(3).each do |task|
    task.update!(completed: true)
  end
end

puts "Seed data created successfully!"
puts "Created #{Transaction.count} transactions with #{TransactionTask.count} total tasks"

# =============================================================================
# E2E Test Data
# =============================================================================
# This section creates data specifically for E2E tests. The uploads have fixed
# UUIDs that match the fixtures in e2e/fixtures/downtown-st-psa.ts
# =============================================================================

puts "Creating E2E test fixtures..."

# 123 Downtown St PSA - E2E Test Fixture
# This upload has a fixed UUID for use in e2e/transaction-form-123-downtown-st.spec.ts
downtown_st_upload = UserUpload.find_or_initialize_by(id: 'd89140fb-7571-4d9e-b2a0-48499879e55a')
downtown_st_upload.assign_attributes(
  user_id: admin.id,
  ai_processing_status: :completed,
  extraction_status: :extracted,
  ai_processing_result: {
    'address' => '123 Downtown St, YourCity, WA 98801',
    'psaType' => 'RESIDENTIAL',
    'amount' => 900000,
    'pendDate' => '11-03-2025',
    'closeDate' => '12-24-2025',
    'earnestMoney' => { 'value' => 9000 },
    'county' => 'Chelan',
    'parcelNumber' => '0000000000111112',
    'titleCo' => 'Pioneer Title',
    'escrowOfficer' => 'Courtney Mitchell',
    'buyersandsellers' => [ {
      'buyers' => [
        { 'firstName' => 'Jane', 'lastName' => 'Austin' },
        { 'firstName' => 'Edgar', 'lastName' => 'Allen Poe' }
      ],
      'sellers' => [
        { 'firstName' => 'Mister', 'lastName' => 'Darcy' },
        { 'firstName' => 'Elisabeth', 'lastName' => 'Darcy' }
      ]
    } ]
  },
  ai_processing_cached_at: Time.current,
  extraction_cached_at: Time.current
)
downtown_st_upload.save!

# Attach the sample PDF file to the E2E test upload
if File.exist?(sample_pdf_path) && !downtown_st_upload.file.attached?
  downtown_st_upload.file.attach(
    io: File.open(sample_pdf_path),
    filename: '123_downtown_st_psa.pdf',
    content_type: 'application/pdf',
    service_name: :local
  )
  puts "Created E2E test upload: 123 Downtown St (#{downtown_st_upload.id}) with attached file"
else
  puts "Created E2E test upload: 123 Downtown St (#{downtown_st_upload.id}) - WARNING: No file attached"
end
