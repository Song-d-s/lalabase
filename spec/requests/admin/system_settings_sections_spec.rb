# frozen_string_literal: true

require 'rails_helper'

# The sections of /admin/system_settings that a save draws again in the open page
# (SystemSettingsController#section_saved). What each setting does is held by the
# specs of its own.
RSpec.describe 'Admin::SystemSettings sections', :ci_guard, type: :request do
  let(:operator) { create(:beuser) }
  let(:stream) { { 'Accept' => 'text/vnd.turbo-stream.html' } }

  before do
    post admin_log_in_path, params: { email: operator.email, password: operator.password }
    expect(response).to redirect_to(admin_dashboard_path)
  end

  # The section a stream puts in the place of the one with the same id.
  def replaced(id)
    template = Nokogiri::HTML(response.body).at_css(%(turbo-stream[action=replace][target="#{id}"] template))
    template.at_css(%(section[id="#{id}"]))
  end

  # A stream that put a section without its id into the page was drawn once: the next
  # save of the same page found nothing to replace.
  {
    'registration-settings' => [:admin_update_registration_path, { allow_registration: 'false' }],
    'deletion-settings' => [:admin_update_deletion_settings_path, { grace_period_days: '14' }],
    'push-delivery-settings' => [:admin_update_push_delivery_path, { push_delivery_enabled: 'false' }]
  }.each do |id, (path, params)|
    it "sends #{id} back with the id it is replaced by" do
      patch public_send(path), params: params, headers: stream

      expect(response.media_type).to eq('text/vnd.turbo-stream.html')
      expect(replaced(id)).to be_present
      expect(replaced(id).at_css('form')['action']).to eq(public_send(path))
      expect(Nokogiri::HTML(response.body).at_css('turbo-stream[action=prepend][target=flash]')).to be_present
    end
  end

  it 'has the same sections on the page' do
    get admin_system_settings_path

    page = Nokogiri::HTML(response.body)
    expect(page.css('.admin-sheet section.sheet-section').pluck('id'))
      .to eq(%w[registration-settings deletion-settings push-delivery-settings ai-quota-settings
                assistant-instructions-settings legal-identity-settings])
    expect(page.css('form form')).to be_empty
  end

  %w[de en].each do |locale|
    it "has every text in #{locale}" do
      I18n.with_locale(locale) { get admin_system_settings_path }
      expect(response.body).not_to match(/translation[ _]missing/i)
    end
  end

  describe 'registration' do
    it 'switches off and on again, and shows the saved state' do
      patch admin_update_registration_path, params: { allow_registration: 'false' }, headers: stream
      expect(SystemSetting.allow_registration?).to be(false)
      expect(replaced('registration-settings').at_css('#registration-toggle')['checked']).to be_nil

      patch admin_update_registration_path, params: { allow_registration: 'true' }, headers: stream
      expect(SystemSetting.allow_registration?).to be(true)
      expect(replaced('registration-settings').at_css('#registration-toggle')['checked']).to be_present
    end

    it 'stores a message while registration is on, and keeps it when the field arrives empty' do
      patch admin_update_registration_path, params: { allow_registration: 'true', registration_disabled_message: 'By invitation only.' }, headers: stream
      expect(SystemSetting.registration_disabled_message).to eq('By invitation only.')

      patch admin_update_registration_path, params: { allow_registration: 'false', registration_disabled_message: '' }, headers: stream
      expect(SystemSetting.registration_disabled_message).to eq('By invitation only.')
      expect(replaced('registration-settings').at_css('textarea').text.strip).to eq('By invitation only.')
    end
  end

  describe 'deletion of accounts' do
    it 'warns where accounts are erased without a waiting time' do
      patch admin_update_deletion_settings_path, params: { grace_period_days: '0' }, headers: stream
      expect(replaced('deletion-settings').at_css('.warn')).to be_present

      patch admin_update_deletion_settings_path, params: { grace_period_days: '30' }, headers: stream
      expect(replaced('deletion-settings').at_css('.warn')).to be_nil
      expect(SystemSetting.account_deletion_grace_period_days).to eq(30)
    end

    # The page says that a job erases the accounts every night. Until 2026-12-17 it said
    # every hour, which the schedule never did: a changed schedule changes the sentence.
    it 'runs as often as the page says' do
      jobs = YAML.safe_load_file(Rails.root.join('config/recurring.yml'), aliases: true).fetch('production').values

      expect(jobs.find { |job| job['class'] == 'ScheduledDeletionJob' }['schedule']).to eq('every day at 3am')
    end
  end

  it 'answers without a script with the page and a flash' do
    patch admin_update_registration_path, params: { allow_registration: 'false' }

    expect(response).to redirect_to(admin_system_settings_path)
    expect(flash[:notice]).to eq(I18n.t('flash.admin.system_settings.registration_updated'))
  end
end
