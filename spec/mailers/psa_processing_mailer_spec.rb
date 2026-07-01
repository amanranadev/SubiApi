require 'rails_helper'

RSpec.describe PsaProcessingMailer, type: :mailer do
  let(:user) { create(:user, email: 'test@example.com', name: 'Test User') }
  let(:user_upload) { create(:user_upload, user: user) }
  let(:user_upload_id) { user_upload.id }
  let(:filename) { user_upload.file.filename.to_s }

  describe '#processing_started' do
    context 'when called with hash (as Noticed does)' do
      let(:params) do
        {
          user: user,
          user_upload_id: user_upload_id,
          filename: filename
        }
      end

      let(:mail) { described_class.processing_started(params) }

      it 'renders the headers' do
        expect(mail.subject).to eq("File Processing Started - #{filename}")
        expect(mail.to).to eq([ user.email ])
        expect(mail.from).to eq([ 'hello@oksubi.com' ])
      end

      it 'renders the body' do
        expect(mail.body.encoded).to include('File Processing Started')
        expect(mail.body.encoded).to include(filename)
        expect(mail.body.encoded).to include('processing your file')
      end

      it 'includes priority headers' do
        expect(mail['X-Priority'].value).to eq('1')
        expect(mail['X-MSMail-Priority'].value).to eq('High')
        expect(mail['Importance'].value).to eq('High')
      end
    end

    context 'when called with keyword arguments' do
      let(:mail) do
        described_class.processing_started(
          user: user,
          user_upload_id: user_upload_id,
          filename: filename
        )
      end

      it 'renders correctly' do
        expect(mail.subject).to eq("File Processing Started - #{filename}")
        expect(mail.to).to eq([ user.email ])
      end
    end

    context 'when filename is missing' do
      let(:params) do
        {
          user: user,
          user_upload_id: user_upload_id,
          filename: nil
        }
      end

      let(:mail) { described_class.processing_started(params) }

      it 'uses default filename' do
        expect(mail.subject).to include('your document')
      end
    end

    context 'when user is missing' do
      let(:params) do
        {
          user: nil,
          user_upload_id: user_upload_id,
          filename: filename
        }
      end

      it 'returns NullMail' do
        mail = described_class.processing_started(params)
        expect(mail.message).to be_a(ActionMailer::Base::NullMail)
      end
    end
  end

  describe '#processing_completed' do
    context 'when called with hash (as Noticed does)' do
      let(:params) do
        {
          user: user,
          user_upload_id: user_upload_id,
          filename: filename
        }
      end

      let(:mail) { described_class.processing_completed(params) }

      it 'renders the headers' do
        expect(mail.subject).to eq("File Processing Completed - #{filename}")
        expect(mail.to).to eq([ user.email ])
        expect(mail.from).to eq([ 'hello@oksubi.com' ])
      end

      it 'renders the body' do
        expect(mail.body.encoded).to include('File Processing Completed')
        expect(mail.body.encoded).to include(filename)
        expect(mail.body.encoded).to include('successfully processed')
      end

      it 'includes priority headers' do
        expect(mail['X-Priority'].value).to eq('1')
        expect(mail['X-MSMail-Priority'].value).to eq('High')
        expect(mail['Importance'].value).to eq('High')
      end
    end

    context 'when called with keyword arguments' do
      let(:mail) do
        described_class.processing_completed(
          user: user,
          user_upload_id: user_upload_id,
          filename: filename
        )
      end

      it 'renders correctly' do
        expect(mail.subject).to eq("File Processing Completed - #{filename}")
        expect(mail.to).to eq([ user.email ])
      end
    end

    context 'when user is missing' do
      let(:params) do
        {
          user: nil,
          user_upload_id: user_upload_id,
          filename: filename
        }
      end

      it 'returns NullMail' do
        mail = described_class.processing_completed(params)
        expect(mail.message).to be_a(ActionMailer::Base::NullMail)
      end
    end
  end
end
