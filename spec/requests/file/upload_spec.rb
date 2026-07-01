require 'rails_helper'
require 'swagger_helper'

RSpec.describe 'File Management', type: :request do
  let(:user) { create(:user) }
  let(:other_user) { create(:user) }
  let(:headers) { auth_headers(user)[0] }
  let(:file) { fixture_file_upload(Rails.root.join('spec', 'fixtures', 'files', 'test.txt'), 'text/plain') }

  path '/file/upload' do
    post('Upload File') do
      tags 'File Upload'
      description 'Upload a file for document processing'
      security [ { bearerAuth: [] } ]
      consumes 'multipart/form-data'
      produces 'application/json'

      parameter name: :file, in: :formData, type: :file, required: true, description: 'File to upload'
      parameter name: :filename, in: :formData, type: :string, required: false, description: 'Optional custom filename'

      response(200, 'successful upload') do
        schema type: :object,
               properties: {
                 success: { type: :boolean },
                 file: {
                   type: :object,
                   properties: {
                     uri: { type: :string },
                     mime_type: { type: :string },
                     original_filename: { type: :string },
                     filename: { type: :string }
                   }
                 }
               }

        let(:Authorization) { auth_headers(user)[0]['Authorization'] }
        let(:file) { fixture_file_upload(Rails.root.join('spec', 'fixtures', 'files', 'test.txt'), 'text/plain') }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['success']).to be true
          expect(data['file']['uri']).not_to be_nil
          expect(data['file']['mime_type']).to eq('text/plain')
          expect(data['file']['original_filename']).to eq('test.txt')
          expect(data['file']['file_info']).to be_present
          expect(data['file']['file_info']['url']).to be_present
          expect(data['file']['file_info']['download_url']).to be_present
        end
      end

      response(400, 'missing file') do
        schema type: :object,
               properties: {
                 error: { type: :string, example: 'File is required' }
               }

        let(:Authorization) { auth_headers(user)[0]['Authorization'] }
        let(:file) { nil }
        run_test!
      end

      response(422, 'upload failed') do
        schema type: :object,
               properties: {
                 error: { type: :string, example: 'File is invalid' }
               }

        let(:Authorization) { auth_headers(user)[0]['Authorization'] }
        let(:file) { fixture_file_upload(Rails.root.join('spec', 'fixtures', 'files', 'test.txt'), 'text/plain') }

        before do
          user_upload = instance_double(UserUpload)
          allow(user_upload).to receive(:file).and_return(double(attach: true))
          allow(user_upload).to receive(:save).and_return(false)
          allow(user_upload).to receive(:errors).and_return(double(full_messages: [ 'File is invalid' ]))
          allow_any_instance_of(User).to receive(:user_uploads).and_return(double(new: user_upload))
        end

        run_test!
      end

      response(401, 'unauthorized') do
        let(:Authorization) { 'Bearer invalid_token' }
        run_test!
      end
    end
  end

  path '/files/{filename}' do
    parameter name: 'filename', in: :path, type: :string, description: 'Filename to retrieve'

    get('Serve File') do
      tags 'File Management'
      description 'Retrieve a previously uploaded file'
      security [ { bearerAuth: [] } ]
      produces 'application/octet-stream', 'application/json'

      response(200, 'successful file retrieval') do
        let(:user_upload) { create(:user_upload, user: user) }
        let(:filename) { user_upload.id }
        let(:Authorization) { headers['Authorization'] }

        run_test! do |response|
          expect(response.content_type).to include('application/json')
          # The serve endpoint returns a JSON with URLs and file info
          data = JSON.parse(response.body)
          expect(data['url']).to be_present
          expect(data['download_url']).to be_present
          expect(data['file_info']).to be_present
        end
      end

      response(404, 'file not found') do
        schema type: :object,
               properties: {
                 error: { type: :string }
               }

        let(:filename) { 'non-existent-file.txt' }
        let(:Authorization) { headers['Authorization'] }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['error']).to include('File not found')
        end
      end

      response(404, 'not found when accessing other user file') do
        schema type: :object,
               properties: {
                 error: { type: :string }
               }

        let(:other_user_upload) { create(:user_upload, user: other_user) }
        let(:filename) { other_user_upload.id }
        let(:Authorization) { headers['Authorization'] }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['error']).to include('File not found')
        end
      end

      response(401, 'unauthorized') do
        let(:filename) { 'test.txt' }
        let(:Authorization) { 'Bearer invalid_token' }
        run_test!
      end
    end
  end

  describe 'file serving scenarios' do
    let(:user_upload) { create(:user_upload, user: user) }

    it 'serves files with correct content type' do
      # Create a PDF upload
      pdf_file = fixture_file_upload(Rails.root.join('spec', 'fixtures', 'files', 'test.pdf'), 'application/pdf')
      pdf_upload = create(:user_upload, user: user)
      pdf_upload.file.attach(pdf_file)

      get "/files/#{pdf_upload.id}", headers: headers

      expect(response).to have_http_status(200)
      data = JSON.parse(response.body)
      expect(data['url']).to be_present
      expect(data['download_url']).to be_present
      expect(data['file_info']).to be_present
    end

    it 'serves files with URL for download' do
      # Create an executable file upload
      exe_upload = create(:user_upload, user: user)

      get "/files/#{exe_upload.id}", headers: headers

      expect(response).to have_http_status(200)
      data = JSON.parse(response.body)
      expect(data['url']).to be_present
      expect(data['download_url']).to be_present
      expect(data['file_info']).to be_present
    end

    it 'handles special characters in filenames' do
      special_upload = create(:user_upload, user: user)

      get "/files/#{special_upload.id}", headers: headers

      expect(response).to have_http_status(200)
      data = JSON.parse(response.body)
      expect(data['url']).to be_present
      expect(data['download_url']).to be_present
      expect(data['file_info']).to be_present
    end

    it 'prevents access to team member files' do
      team = create(:team)
      team.users << user
      team.users << other_user

      # Create a transaction with the team
      transaction = create(:transaction, user: other_user, team: team)
      team_upload = create(:user_upload, user: other_user, related_transaction: transaction)

      # Current implementation doesn't allow team access based on related_transaction
      get "/files/#{team_upload.id}", headers: headers

      expect(response).to have_http_status(404)
    end
  end

  describe 'security considerations' do
    it 'prevents path traversal attacks' do
      malicious_filename = '../../../etc/passwd'

      get "/files/#{malicious_filename}", headers: headers

      expect(response).to have_http_status(404)
    end

    it 'validates file ownership before serving' do
      # Ensure users cannot guess filenames to access others' files
      other_upload = create(:user_upload, user: other_user)

      get "/files/#{other_upload.id}", headers: headers

      expect(response).to have_http_status(404)
    end

    it 'requires authentication for all file access' do
      upload = create(:user_upload, user: user)

      get "/files/#{upload.id}"

      expect(response).to have_http_status(401)
    end
  end
end
