# frozen_string_literal: true

require 'rails_helper'

# The menu of the admin area (admin/common/_navigation): one sidebar, which is the drawer
# of a phone as well. Until 2026-12-17 the menu was drawn twice, for the desk and for the
# phone, and an entry could be missing in one of them.
RSpec.describe 'Admin navigation', type: :request do
  let(:admin_beuser) { create(:beuser, firstname: 'Nora') }
  let(:user) { create(:user) }
  let(:organisation) { create(:organisation) }

  before { post admin_log_in_path, params: { email: admin_beuser.email, password: admin_beuser.password } }

  def navigation
    Nokogiri::HTML(response.body).css('#admin-navigation')
  end

  def current_entries
    navigation.css('nav a[aria-current="page"]').map { |link| link.text.squish }
  end

  # The entries of this application. The operator console adds its own, and its CI runs
  # this file too.
  it 'has every entry once, in its group' do
    Lalabase::AdminExtensions.with_empty_registry { get admin_dashboard_path }

    expect(navigation.size).to eq(1)
    groups = navigation.css('nav ul').to_h { |list| [list['aria-labelledby'], list.css('a').map { |link| link['href'] }] }
    expect(groups).to eq(
      nil => [admin_dashboard_path],
      'admin-navigation-management' => [admin_organisations_path, admin_users_path, admin_beusers_path],
      'admin-navigation-monitoring' => [admin_user_activities_path, security_admin_user_activities_path, '/admin/jobs',
                                        admin_email_logs_path, admin_deletion_register_path, admin_monitoring_path,
                                        deleted_admin_users_path],
      'admin-navigation-settings' => [admin_system_settings_path, admin_ai_credentials_path, admin_ai_packages_path,
                                      admin_prompt_personas_path]
    )
    expect(navigation.css('nav a').map { |link| link.text.strip }).to all(be_present)
  end

  it 'leads to the own account and out' do
    get admin_dashboard_path

    account = navigation.at_css('.admin-account')
    expect(account.at_css('summary').text.squish).to eq('Nora')
    expect(account.css('a').map { |link| link['href'] })
      .to eq([edit_admin_beuser_path(admin_beuser), edit_password_admin_beuser_path(admin_beuser), admin_log_out_path])
    expect(account.text).to include(admin_beuser.email)
  end

  it 'names an operator without a first name by the address' do
    admin_beuser.update_columns(firstname: '')
    get admin_dashboard_path

    expect(navigation.at_css('.admin-account summary').text.squish).to eq(admin_beuser.email)
  end

  # Two entries share the controller of the users, two the one of the activities.
  {
    admin_dashboard: 'Dashboard',
    admin_organisations: 'Organisationen',
    admin_organisation: 'Organisationen',
    admin_users: 'Benutzer',
    admin_user: 'Benutzer',
    new_admin_user: 'Benutzer',
    deleted_admin_users: 'Gelöschte User',
    admin_beusers: 'Backend-Admins',
    admin_user_activities: 'Alle Aktivitäten',
    security_admin_user_activities: 'Sicherheitsereignisse',
    admin_email_logs: 'E-Mail-Dashboard',
    admin_deletion_register: 'Löschverzeichnis',
    admin_monitoring: 'System-Monitoring',
    admin_system_settings: 'Systemeinstellungen',
    admin_ai_credentials: 'KI-Zugangsdaten',
    admin_ai_packages: 'KI-Pakete',
    admin_prompt_personas: 'Chat-Personas'
  }.each do |route, entry|
    it "marks #{entry} and nothing else on #{route}" do
      record = { admin_user: user, admin_organisation: organisation }[route]
      get public_send(:"#{route}_path", *record)

      expect(current_entries).to eq([entry])
    end
  end

  # What the operator console registers (Lalabase::AdminExtensions) stands in the same
  # menu, once, in its group.
  it 'draws each slot of the operator console once' do
    allow(Lalabase::AdminExtensions).to receive(:partials_for).and_call_original
    get admin_dashboard_path

    expect(Lalabase::AdminExtensions).to have_received(:partials_for).with(:navigation_management).once
    expect(Lalabase::AdminExtensions).to have_received(:partials_for).with(:navigation_monitoring).once
  end
end
