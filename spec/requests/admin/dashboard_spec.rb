# frozen_string_literal: true

require 'rails_helper'

# The start page of the admin area: what came in last, and what runs here. Nothing else:
# the pages themselves are reached through the menu beside it (navigation_spec.rb).
RSpec.describe 'Admin::Dashboard', type: :request do
  let(:admin_beuser) { create(:beuser) }

  def section(key)
    page.at_css("section[aria-labelledby='dashboard-#{key}']")
  end

  def page
    Nokogiri::HTML(response.body)
  end

  def names(key)
    section(key).css('li strong').map(&:text)
  end

  def email(subject, **attributes)
    ActsAsTenant.without_tenant do
      EmailLog.create!(source: 'spec', status: :sent, subject: subject, recipient_email: 'clara@example.com', **attributes)
    end
  end

  def join(user, organisation)
    ActsAsTenant.with_tenant(organisation) do
      create(:membership, user: user, organisation: organisation, role: create(:role, organisation: organisation))
    end
  end

  it 'requires a logged-in operator' do
    get admin_dashboard_path

    expect(response).to redirect_to(admin_log_in_path)
  end

  context 'with an operator' do
    before { post admin_log_in_path, params: { email: admin_beuser.email, password: admin_beuser.password } }

    it 'says so where nothing came in yet' do
      User.delete_all
      get admin_dashboard_path

      expect(response).to have_http_status(:ok)
      %w[organisations users emails].each do |key|
        expect(section(key).text).to include(I18n.t("admin.dashboard.#{key}_empty"))
      end
    end

    it 'lists the three newest organisations, each leading to its page' do
      old, *newest = [4, 3, 2, 1].map { |days| create(:organisation, name: "Atelier #{days}", created_at: days.days.ago) }
      join(create(:user), newest.last)

      get admin_dashboard_path

      expect(names('organisations')).to eq(['Atelier 1', 'Atelier 2', 'Atelier 3'])
      expect(section('organisations').css('li a').map { |link| link['href'] })
        .to eq(newest.reverse.map { |organisation| admin_organisation_path(organisation) })
      expect(section('organisations').css('li small').map(&:text)).to eq(['1 Mitglied', '0 Mitglieder', '0 Mitglieder'])
      expect(response.body).not_to include(old.name)
      expect(section('organisations').at_css("header a[href='#{admin_organisations_path}']")).to be_present
    end

    # The same people the list of the users shows: no account of the system, no deleted one.
    it 'lists the three newest users, each leading to their page' do
      create(:user, first_name: 'Alt', last_name: 'Bekannt', created_at: 9.days.ago)
      people = [['Clara', 3], ['Jonas', 2], ['Mira', 1]].map do |name, days|
        create(:user, first_name: name, last_name: 'Voss', email: "#{name.downcase}@example.com", created_at: days.days.ago)
      end
      User.system
      create(:user, first_name: 'Geloescht', last_name: 'Konto', deleted_at: Time.current)
      north = create(:organisation, name: 'Werkstatt Nord')
      [people.last, people.second].each { |user| join(user, north) }
      join(people.last, create(:organisation, name: 'Atelier Birke'))

      get admin_dashboard_path

      expect(names('users')).to eq(['Mira Voss', 'Jonas Voss', 'Clara Voss'])
      expect(section('users').css('li a').map { |link| link['href'] }).to eq(people.reverse.map { |user| admin_user_path(user) })
      expect(section('users').css('li small').map(&:text))
        .to eq(['mira@example.com · Atelier Birke +1', 'jonas@example.com · Werkstatt Nord', 'clara@example.com · Ohne Organisation'])
    end

    # A queued or failed mail was not sent: it stands in the e-mail dashboard.
    it 'lists the five mails sent last, by the moment they were sent' do
      organisation = create(:organisation, name: 'Werkstatt Nord')
      6.downto(1) { |hours| email("Mail #{hours}", sent_at: hours.hours.ago, created_at: (10 - hours).hours.ago) }
      email('Wartend', status: :queued)
      email('Fehlgeschlagen', status: :failed)
      email('', sent_at: 1.minute.ago, recipient_email: 'a+b@example.com', organisation: organisation)

      get admin_dashboard_path

      expect(names('emails')).to eq(['Ohne Betreff', 'Mail 1', 'Mail 2', 'Mail 3', 'Mail 4'])
      first = section('emails').at_css('li a')
      expect(first.text.squish).to eq('Ohne Betreff a+b@example.com Werkstatt Nord vor einer Minute')
      expect(first['href']).to eq('/admin/email_logs?search=a%2Bb%40example.com')
      expect(section('emails').css('.admin-overview__organisation').map(&:text)).to eq(['Werkstatt Nord', '–', '–', '–', '–'])
    end

    # Within a day the time alone would not say which day: the date stands beside it.
    it 'names the date beside a deployment of the last hours' do
      deployed_at = 2.hours.ago
      allow(Lalabase::Deployment).to receive_messages(commit: 'abc123', deployed_at: deployed_at)
      get admin_dashboard_path

      expect(page.at_css('.admin-overview__deployment dd').text).to eq("vor etwa 2 Stunden · #{I18n.l(deployed_at.to_date)}")
    end

    it 'names the deployment that runs' do
      commit = '0a914a17f3c2b1d4e5f60718293a4b5c6d7e8f90'
      deployed_at = 3.days.ago
      allow(Lalabase::Deployment).to receive_messages(commit: commit, deployed_at: deployed_at)
      get admin_dashboard_path

      deployment = page.at_css('.admin-overview__deployment')
      expect(deployment.text.squish).to eq("Letztes Deployment #{I18n.l(deployed_at.to_date)} Commit 0a914a17f")
      expect(deployment.at_css('code')['title']).to eq(commit)

      allow(Lalabase::Deployment).to receive_messages(commit: nil, deployed_at: nil)
      get admin_dashboard_path
      expect(page.at_css('.admin-overview__deployment').text.squish).to eq('Letztes Deployment Unbekannt Commit Unbekannt')
    end

    it 'shows the three lists and the deployment and nothing else' do
      get admin_dashboard_path

      expect(page.css('main h2').map(&:text)).to eq(['Neue Organisationen', 'Neue Benutzer', 'Zuletzt versendete E-Mails'])
    end
  end
end
