require 'rails_helper'

RSpec.describe UserUpload, type: :model do
  let(:user) { create(:user) }
  let(:user_upload) { create(:user_upload, user: user) }

  describe 'associations' do
    it { should belong_to(:user) }
    it { should belong_to(:related_transaction).class_name('Transaction').optional }
  end

  describe 'enums' do
    it { should define_enum_for(:ai_processing_status).with_values(not_processed: 0, processing: 1, completed: 2, failed: 3) }
  end

  describe 'AI processing caching' do
    describe '#ai_processing_cached?' do
      context 'when processing is completed with result and timestamp' do
        before do
          user_upload.update!(
            ai_processing_status: :completed,
            ai_processing_result: { 'test' => 'data' },
            ai_processing_cached_at: Time.current
          )
        end

        it 'returns true' do
          expect(user_upload.ai_processing_cached?).to be true
        end
      end

      context 'when processing is not completed' do
        before do
          user_upload.update!(ai_processing_status: :not_processed)
        end

        it 'returns false' do
          expect(user_upload.ai_processing_cached?).to be false
        end
      end

      context 'when processing is completed but no result' do
        before do
          user_upload.update!(
            ai_processing_status: :completed,
            ai_processing_result: nil,
            ai_processing_cached_at: Time.current
          )
        end

        it 'returns false' do
          expect(user_upload.ai_processing_cached?).to be false
        end
      end

      context 'when processing is completed but no timestamp' do
        before do
          user_upload.update!(
            ai_processing_status: :completed,
            ai_processing_result: { 'test' => 'data' },
            ai_processing_cached_at: nil
          )
        end

        it 'returns false' do
          expect(user_upload.ai_processing_cached?).to be false
        end
      end
    end

    describe '#cached_ai_processing_result' do
      context 'when processing is cached' do
        let(:test_result) { { 'test' => 'data', 'amount' => 100 } }

        before do
          user_upload.update!(
            ai_processing_status: :completed,
            ai_processing_result: test_result,
            ai_processing_cached_at: Time.current
          )
        end

        it 'returns the cached result' do
          expect(user_upload.cached_ai_processing_result).to eq(test_result)
        end
      end

      context 'when processing is not cached' do
        before do
          user_upload.update!(ai_processing_status: :not_processed)
        end

        it 'returns nil' do
          expect(user_upload.cached_ai_processing_result).to be_nil
        end
      end
    end

    describe '#cache_ai_processing_result!' do
      let(:test_result) { { 'transaction_data' => { 'amount' => 500 } } }

      it 'caches the result and updates status and timestamp' do
        expect {
          user_upload.cache_ai_processing_result!(test_result)
        }.to change { user_upload.reload.ai_processing_status }.to('completed')
         .and change { user_upload.reload.ai_processing_result }.to(test_result)
         .and change { user_upload.reload.ai_processing_cached_at }.from(nil)
      end
    end

    describe '#mark_ai_processing_in_progress!' do
      it 'updates status to processing' do
        expect {
          user_upload.mark_ai_processing_in_progress!
        }.to change { user_upload.reload.ai_processing_status }.to('processing')
      end
    end

    describe '#mark_ai_processing_failed!' do
      it 'updates status to failed' do
        expect {
          user_upload.mark_ai_processing_failed!
        }.to change { user_upload.reload.ai_processing_status }.to('failed')
      end
    end
  end
end
