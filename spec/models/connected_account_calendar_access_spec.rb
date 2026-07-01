require 'rails_helper'

RSpec.describe ConnectedAccount, type: :model do
  let(:user) { create(:user) }

  describe '#needs_calendar_consent?' do
    context 'when the account has no refresh token' do
      let(:connected_account) do
        create(:connected_account,
               user: user,
               provider: 'google_oauth2',
               auth_data: {
                 'token' => 'some_token',
                 'refresh_token' => nil
               })
      end

      it 'returns true' do
        expect(connected_account.needs_calendar_consent?).to be true
      end
    end

    context 'when the account has a refresh token but calendar access fails' do
      let(:connected_account) do
        create(:connected_account,
               user: user,
               provider: 'google_oauth2',
               auth_data: {
                 'token' => 'valid_token',
                 'refresh_token' => 'refresh_token',
                 'expires_at' => (Time.now + 1.hour).to_i * 1000
               })
      end

      it 'returns true when calendar access check fails' do
        # Mock the calendar service to return nil (auth error)
        calendar_service = instance_double(GoogleCalendar::GoogleCalendarService)
        allow(GoogleCalendar::GoogleCalendarService).to receive(:new).and_return(calendar_service)
        allow(calendar_service).to receive(:list_calendars).and_return(nil)

        expect(connected_account.needs_calendar_consent?).to be true
      end

      it 'returns false when calendar access check succeeds' do
        # Mock the calendar service to return an array (success)
        calendar_service = instance_double(GoogleCalendar::GoogleCalendarService)
        allow(GoogleCalendar::GoogleCalendarService).to receive(:new).and_return(calendar_service)
        allow(calendar_service).to receive(:list_calendars).and_return([])

        expect(connected_account.needs_calendar_consent?).to be false
      end
    end
  end

  describe '#has_valid_scope_access?' do
    let(:connected_account) do
      create(:connected_account,
             user: user,
             provider: 'google_oauth2',
             auth_data: {
               'token' => 'valid_token',
               'refresh_token' => 'refresh_token',
               'expires_at' => (Time.now + 1.hour).to_i * 1000
             })
    end

    context 'when checking calendar scope' do
      it 'returns true when calendar access is valid' do
        calendar_service = instance_double(GoogleCalendar::GoogleCalendarService)
        allow(GoogleCalendar::GoogleCalendarService).to receive(:new).and_return(calendar_service)
        allow(calendar_service).to receive(:list_calendars).and_return([ { id: '1', name: 'Test' } ])

        expect(connected_account.has_valid_scope_access?('calendar')).to be true
      end

      it 'returns false when calendar access fails' do
        calendar_service = instance_double(GoogleCalendar::GoogleCalendarService)
        allow(GoogleCalendar::GoogleCalendarService).to receive(:new).and_return(calendar_service)
        allow(calendar_service).to receive(:list_calendars).and_return(nil)

        expect(connected_account.has_valid_scope_access?('calendar')).to be false
      end

      it 'returns false when authorization error is raised' do
        calendar_service = instance_double(GoogleCalendar::GoogleCalendarService)
        allow(GoogleCalendar::GoogleCalendarService).to receive(:new).and_return(calendar_service)
        allow(calendar_service).to receive(:list_calendars).and_raise(Signet::AuthorizationError.new('Token revoked'))

        expect(connected_account.has_valid_scope_access?('calendar')).to be false
      end
    end

    context 'when checking other scopes' do
      it 'returns true when token is present' do
        expect(connected_account.has_valid_scope_access?('profile')).to be true
      end
    end
  end
end
