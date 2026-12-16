# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Membership management', :ci_guard, type: :request do
  let(:organisation) { create(:organisation) }
  let(:admin) { create(:user) }
  let(:member) { create(:user, first_name: 'Anna', last_name: 'Berg') }
  let(:role) { create(:role, organisation: organisation, title: 'Standard-Benutzer') }
  let(:admin_membership) { create(:membership, organisation: organisation, user: admin, role: create(:admin_role, organisation: organisation)) }
  let(:membership) { create(:membership, organisation: organisation, user: member, role: role) }
  let(:invitation) { create(:invitation, organisation: organisation, inviter: admin, email: 'invitee@example.com', sent_at: 1.day.ago) }

  before do
    @previous_queue_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    ActsAsTenant.current_tenant = organisation
    admin_membership
    membership
    invitation
    sign_in admin
  end

  after do
    ActsAsTenant.current_tenant = nil
    ActiveJob::Base.queue_adapter = @previous_queue_adapter
  end

  def workspace
    Nokogiri::HTML(response.body).at_css('#members_workspace')
  end

  it 'renders a single destination per member and no controls that can change the list' do
    get organisation_memberships_path(organisation)

    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include(invitation.token, 'tr[data-href]')
    expect(workspace.css('thead th').map { |header| header.text.squish }).to eq(['Name ↑', 'Rolle', 'Zugang', 'Seit'])
    expect(workspace.at_css("#membership_#{membership.id} time").text).to eq(I18n.l(membership.created_at.to_date))
    # The invite is the head's "+" since 2026-11-11, outside the workspace frame.
    invite = Nokogiri::HTML(response.body).css("a[href='#{new_organisation_invitation_path(organisation)}'][title='#{I18n.t('member_management.invite')}']")
    expect(invite.size).to eq(1)
    expect(workspace.at_css("#membership_#{admin_membership.id}").text).to include('du')
    expect(workspace.css('.members-row form, .members-row select, .members-row details, .members-row button')).to be_empty
    row = workspace.at_css("#membership_#{membership.id}")
    expect(row.css('a').pluck('href')).to eq([organisation_memberships_path(organisation, membership_id: membership.id)])
    expect(row.at_css('.members-col-role').text).to include(role.title)
    expect(row.at_css('.members-col-access').text).to include('aktiv')
    expect(workspace.css('input[type="search"]')).to be_empty
  end

  # An invitation sent for conversations is sent again on the line of a conversation, by
  # somebody who takes part: its period runs per conversation, and one from here would bring
  # the address into none of them (InvitationPolicy#resend?).
  it 'shows the effective fallback and offers neither the link nor a resend for conversation invitations' do
    private_invitation = create(:invitation, organisation: organisation, conversation_only: true)
    get organisation_memberships_path(organisation, invitation_id: private_invitation.id)

    panel = workspace.at_css('.members-invitation-panel')
    expect(panel.at_css('select[name="invitation[role_id]"] option[value=""]').text).to eq(I18n.t('organisations.roles.index.role_labels.guest'))
    expect(response.body).not_to include(copy_link_organisation_invitation_path(organisation, private_invitation))
    expect(response.body).not_to include(resend_organisation_invitation_path(organisation, private_invitation))
    expect(panel.text).to include(I18n.t('member_management.withdraw'))
    expect(workspace.at_css('.members-row--selected').text).to include(I18n.t('organisations.roles.index.role_labels.guest'))
  end

  it 'shows a read-only list without invitation controls or role dropdowns for non-admins' do
    sign_in member
    get organisation_memberships_path(organisation)

    expect(response).to have_http_status(:ok)
    expect(workspace.css('select, .more-menu, #pending-invitations, [data-member-link], .members-row[data-action]')).to be_empty
    expect(Nokogiri::HTML(response.body).css("a[href='#{new_organisation_invitation_path(organisation)}']")).to be_empty
    expect(response.body).not_to include(invitation.email, invitation.token)
  end

  it 'only accepts one id for a membership or invitation detail' do
    get organisation_memberships_path(organisation, membership_id: [membership.id])
    expect(response).to have_http_status(:bad_request)
    sign_in admin
    get organisation_memberships_path(organisation, invitation_id: [invitation.id])
    expect(response).to have_http_status(:bad_request)
  end

  it 'opens the selected membership beside the list and redirects legacy edit links there' do
    get edit_organisation_membership_path(organisation, membership)
    expect(response).to redirect_to(organisation_memberships_path(organisation, membership_id: membership.id))
    follow_redirect!

    expect(workspace.css('.members-panel').size).to eq(1)
    expect(workspace.at_css('.members-row--selected')['id']).to eq("membership_#{membership.id}")
    panel = workspace.at_css('.members-panel')
    expect(panel.text).to include(member.email)
    expect(panel.text).not_to include('Fertig', 'Änderungen greifen sofort.')
    expect(panel.css('footer')).to be_empty
    expect(panel.css('select[aria-describedby~="membership-save-status"]').size).to eq(1)
    expect(panel.css('select option').pluck('value')).to contain_exactly('', role.id, admin_membership.role_id)
    expect(panel.at_css('#membership-tab[aria-current="page"]').text).to eq('Mitgliedschaft')
    expect(panel.at_css('#membership_access_toggle').text).to include('Zugang sperren')
    expect(panel.at_css('button.members-danger').text).to include('Aus Organisation entfernen')
    expect(panel.at_css('header a')['aria-label']).to eq('Mitgliedschaft schließen')
  end

  it 'warns about restoring administrative access before unblocking an admin' do
    membership.update!(active: false, role: admin_membership.role)
    get organisation_memberships_path(organisation, membership_id: membership.id)
    question = workspace.at_css('#membership_access_toggle').ancestors('form').first['data-turbo-confirm']
    expect(question).to include(member.full_name, I18n.t('organisations.memberships.index.role_labels.account_admin'), I18n.t('member_management.grant_admin'))
  end

  # One question per state of access, each naming what follows; the toggle always
  # sends the opposite of the saved state.
  describe 'the question before a change of access' do
    def toggle(target)
      get organisation_memberships_path(organisation, membership_id: target.id)
      workspace.at_css('#membership_access_toggle').ancestors('form').first
    end

    def question(target) = toggle(target)['data-turbo-confirm']
    def sent_state(target) = toggle(target).at_css('input[name="membership[active]"]')['value']
    def details = { name: member.full_name, organisation: organisation.name }

    it 'asks to block an active member and adds, after a request of today, that it confirms no handover' do
      expect(question(membership)).to eq(I18n.t('member_management.confirm_block', **details))
      expect(sent_state(membership)).to eq('false')

      post organisation_membership_handover_request_path(organisation, membership)
      expect(question(membership))
        .to eq("#{I18n.t('member_management.confirm_block', **details)} #{I18n.t('member_management.handover_unconfirmed')}")
    end

    it 'asks an admin who blocks themselves in the words for oneself' do
      create(:membership, organisation: organisation, user: create(:user), role: admin_membership.role)

      expect(question(admin_membership))
        .to eq(I18n.t('member_management.confirm_block_self', name: admin.full_name, organisation: organisation.name))
    end

    it 'names the role that comes back with access, and says when there is none' do
      membership.update!(active: false, role: create(:role, organisation: organisation, title: 'Redaktion'))
      expect(question(membership)).to eq(I18n.t('member_management.confirm_unblock', **details, role: 'Redaktion'))
      expect(sent_state(membership)).to eq('true')

      membership.update_column(:role_id, nil)
      expect(question(membership)).to eq(I18n.t('member_management.confirm_unblock_without_role', **details))
    end
  end

  it 'describes each role choice before it is applied, from the role the member holds' do
    role.update!(description: 'Bearbeitet Tickets der Projekte.')
    get organisation_memberships_path(organisation, membership_id: membership.id)

    options = workspace.css('.members-panel select[name="membership[role_id]"] option').index_by { |option| option['value'] }
    admin_title = I18n.t('organisations.memberships.index.role_labels.account_admin')
    expect(options[''].to_h.slice('data-change', 'data-admin'))
      .to eq('data-change' => I18n.t('member_management.role_removal', name: member.full_name, previous: role.title))
    expect(options[admin_membership.role_id].to_h.slice('data-change', 'data-admin'))
      .to eq('data-change' => I18n.t('member_management.role_change', name: member.full_name, previous: role.title, role: admin_title),
             'data-admin' => 'true')
    expect(options[role.id].to_h.slice('data-admin', 'data-description', 'selected'))
      .to eq('data-admin' => 'false', 'data-description' => 'Bearbeitet Tickets der Projekte.', 'selected' => 'selected')
  end

  it 'answers a removal with the list as it stood, and keeps the member open when the removal fails' do
    order = { q: 'Anna', sort: 'role', direction: 'desc' }
    delete organisation_membership_path(organisation, membership), params: order.merge(membership_id: membership.id, status: 'failed')

    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(organisation_memberships_path(organisation, **order))
    expect(Membership.exists?(membership.id)).to be(false)

    other = create(:membership, organisation: organisation, user: create(:user), role: role)
    allow_any_instance_of(RemoveMembershipService).to receive_messages(call: false, errors: ['Kaputt-Gnu'])
    delete organisation_membership_path(organisation, other), params: order

    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(organisation_memberships_path(organisation, **order, membership_id: other.id))
    expect(flash[:alert]).to include('Kaputt-Gnu')
    expect(other.reload).to be_persisted
  end

  it 'explains the last admin restriction and hides removal and handover for oneself' do
    get organisation_memberships_path(organisation, membership_id: admin_membership.id)
    panel = workspace.at_css('.members-panel')
    expect(panel.text).to include(I18n.t('member_management.last_admin'))
    expect(panel.css('select[disabled], #membership_access_toggle[disabled]').size).to eq(2)
    expect(panel.css('button.members-danger, [data-handover-first]')).to be_empty
    create(:membership, organisation: organisation, user: create(:user), role: admin_membership.role)
    get organisation_memberships_path(organisation, membership_id: admin_membership.id)
    panel = workspace.at_css('.members-panel')
    expect(panel.text).to include(I18n.t('member_management.lose_admin'))
    expect(panel.css('select[disabled], #membership_access_toggle[disabled], button.members-danger, [data-handover-first]')).to be_empty
  end

  describe 'activity lane' do
    def lane = workspace.at_css('.members-activity')

    def log(trait, **attributes)
      create(:user_activity, trait, user: member, organisation: organisation, **attributes)
    end

    it 'keeps list state when opening, sorting and closing, and switches cleanly to the role panel' do
      order = { q: 'Anna', sort: 'role', direction: 'desc' }
      get organisation_memberships_path(organisation, **order, membership_id: membership.id)
      link = workspace.at_css('#activity-tab')
      expect(link['href']).to eq(organisation_memberships_path(organisation, **order, user_id: member.id))
      expect(link['data-turbo-frame']).not_to eq('_top')

      get link['href'], params: { status: 'failed', items: 10 }, headers: { 'Turbo-Frame' => 'members_workspace' }
      expect(workspace.at_css('.members-row--selected')['id']).to eq("membership_#{membership.id}")
      expect(workspace.css('.members-panel')).to be_empty
      expect(lane.at_css('header a')['href']).to eq(organisation_memberships_path(organisation, **order))
      expect(lane.text).to include('Keine Aktivitäten für diese Filter')
      expect(workspace.at_css('.members-col-name a')['href']).to include('sort=name', "user_id=#{member.id}", 'status=failed')
      expect(lane.at_css('#membership-tab')['href']).to eq(organisation_memberships_path(organisation, **order, membership_id: membership.id, status: 'failed', items: 10))
    end

    it 'keeps the activity tab but drops the previous history when comparing people' do
      get organisation_memberships_path(organisation, sort: 'role', user_id: member.id, status: 'failed', page: 2)

      expect(workspace.at_css('.members-row--selected a')['href']).to eq(organisation_memberships_path(organisation, sort: 'role'))
      expect(workspace.at_css("#membership_#{admin_membership.id} a")['href']).to eq(organisation_memberships_path(organisation, sort: 'role', user_id: admin.id))
      expect(workspace.at_css('#activity-tab[aria-current="page"]')).to be_present
    end

    it 'shows only this organisation and member, including a blocked member, on an old link' do
      membership.update!(active: false)
      log(:role_assigned, created_at: 2.days.ago)
      log(:login, ip_address: '192.0.2.45', user_agent: 'Mozilla/5.0 (Test Browser)')
      log(:login, user: admin, ip_address: '192.0.2.46')
      log(:login, organisation: create(:organisation), ip_address: '192.0.2.47')
      get organisation_user_activities_path(organisation, user_id: member.id)

      expect(lane.text).to include('Anna Berg', 'gesperrt', role.title, I18n.l(membership.created_at.to_date))
      expect(lane.css('ol li').map { |row| row.text.squish }).to match([/Anmeldung .*Erfolgreich.*192.0.2.45.*Test Browser/, /Rolle 'Admin' zugewiesen/])
      expect(lane.text.scan('192.0.2.45').size).to eq(1)
      expect(lane.css('dl').first.css('dd').map(&:text)).to eq(%w[2 1 0 0])
      expect(lane.css('dl').last.css('dt').map(&:text)).to contain_exactly('Authentifizierung', 'Berechtigungen')
    end

    it 'filters the log inclusively by date, status and category without narrowing the statistics' do
      day = Date.current
      log(:login_failed, created_at: day.beginning_of_day, failure_reason: 'At midnight')
      log(:login_failed, created_at: 2.days.ago, failure_reason: 'Too early')
      log(:login, created_at: day.beginning_of_day)
      log(:account_locked, created_at: day.beginning_of_day)
      get organisation_memberships_path(organisation, user_id: member.id, date_from: day, date_to: day, status: 'failed', category: 'auth')

      expect(lane.css('ol li').size).to eq(1)
      expect(lane.at_css('ol li').text).to include('At midnight', 'Fehlgeschlagen')
      expect(lane.css('dl').first.css('dd').map(&:text)).to eq(%w[4 1 1 1])
      reset = lane.css('a').find { |a| a.text.strip == 'Zurücksetzen' }
      expect(reset['href']).to eq(organisation_memberships_path(organisation, user_id: member.id))
    end

    { 'beyond the database' => '+999999-01-01', 'before the database' => '-5000-01-01',
      'over the parser limit' => "2026-01-01#{'0' * 200}", 'no date' => 'yesterday' }.each do |kind, value|
      it "ignores a date #{kind}" do
        log(:login, created_at: 2.days.ago)
        get organisation_memberships_path(organisation, user_id: member.id, date_from: value, date_to: value)

        expect(response).to have_http_status(:ok)
        expect(lane.css('ol li').size).to eq(1)
      end
    end

    # The ends of MembershipActivityQuery::DATES: inside a date filters, outside it is ignored.
    { { date_from: '9999-12-31' } => 0, { date_from: '10000-01-01' } => 1,
      { date_to: '0001-01-01' } => 0, { date_to: '0000-12-31' } => 1 }.each do |filter, rows|
      it "shows #{rows} row(s) for #{filter}" do
        log(:login, created_at: 2.days.ago)
        get organisation_memberships_path(organisation, user_id: member.id, **filter)

        expect(response).to have_http_status(:ok)
        expect(lane.css('ol li').size).to eq(rows)
      end
    end

    it 'keeps the whole last day and nothing of the days around the range' do
      day = 3.days.ago.to_date
      log(:login, created_at: (day - 1).end_of_day, ip_address: '192.0.2.1')
      log(:login, created_at: day.beginning_of_day, ip_address: '192.0.2.2')
      log(:login, created_at: day.end_of_day, ip_address: '192.0.2.3')
      log(:login, created_at: (day + 1).beginning_of_day, ip_address: '192.0.2.4')
      get organisation_memberships_path(organisation, user_id: member.id, date_from: day, date_to: day)

      expect(lane.css('ol li').map { |row| row.text[/192\.0\.2\.\d/] }).to eq(%w[192.0.2.3 192.0.2.2])
    end

    it 'narrows the log to one action and counts what the filter left in the head' do
      log(:login)
      log(:login_failed)
      log(:role_assigned)
      get organisation_memberships_path(organisation, user_id: member.id, action_type: 'login_failed')

      expect(lane.css('ol li').size).to eq(1)
      expect(lane.at_css('ol li').text).to include('Fehlgeschlagene Anmeldung')
      expect(lane.at_css('#activity-tab span').text).to eq('1')
      expect(lane.css('dl').first.css('dd').first.text).to eq('3')
    end

    it 'lists the categories by their count, the largest first' do
      log(:role_assigned)
      log(:role_assigned)
      log(:login)
      get organisation_memberships_path(organisation, user_id: member.id)

      expect(lane.css('dl').last.css('dt').map(&:text)).to eq(%w[Berechtigungen Authentifizierung])
      expect(lane.css('dl').last.css('dd').map(&:text)).to eq(%w[2 1])
    end

    it 'treats a member of another organisation as no member, whatever they logged here' do
      stranger = create(:user)
      other = create(:organisation)
      ActsAsTenant.with_tenant(other) { create(:membership, organisation: other, user: stranger, role: create(:role, organisation: other)) }
      create(:user_activity, :login, user: stranger, organisation: organisation, ip_address: '192.0.2.9')
      get organisation_memberships_path(organisation, user_id: stranger.id)

      expect(response).to redirect_to(organisation_memberships_path(organisation))
      expect(flash[:alert]).to eq(I18n.t('flash.user_activities.not_member'))
    end

    it 'tells a member without the right that they may not read the log' do
      sign_in member
      get organisation_memberships_path(organisation, user_id: member.id)

      expect(response).to redirect_to(organisation_memberships_path(organisation))
      expect(flash[:alert]).to eq(I18n.t('flash.user_activities.no_view_permission'))
    end

    it 'denies other members and users who have no membership here' do
      log(:login, ip_address: '192.0.2.45')
      get organisation_memberships_path(organisation, user_id: create(:user).id)
      expect(response).to redirect_to(organisation_memberships_path(organisation))
      sign_in member
      get organisation_memberships_path(organisation, user_id: member.id)
      expect(response).to redirect_to(organisation_memberships_path(organisation))
      get organisation_user_activities_path(organisation, user_id: admin.id)
      expect(response).to redirect_to(organisation_memberships_path(organisation))
    end
  end

  it 'updates just the selected field and preserves the open panel and filters' do
    patch organisation_membership_path(organisation, membership), params: { membership: { active: false }, membership_id: membership.id, q: 'Anna', sort: 'role' }

    expect(response).to have_http_status(:see_other)
    expect(membership.reload).not_to be_active
    expect(membership.role_id).to eq(role.id)
    follow_redirect!
    expect(workspace.at_css('.members-panel').text).to include('Anna')
    expect(workspace.at_css('#membership-save-status').text).to include('Zugang gesperrt.')
    expect(workspace.at_css('.members-row--selected').text).to include('gesperrt')
  end

  it 'confirms a role change in the panel that made it' do
    other_role = create(:role, organisation: organisation, title: 'Projektleitung')
    patch organisation_membership_path(organisation, membership), params: { membership: { role_id: other_role.id }, membership_id: membership.id }
    follow_redirect!

    expect(workspace.at_css('#membership-save-status').text.squish).to eq('Rolle gespeichert.')
  end

  it 'confirms a reactivation in the panel that made it' do
    membership.update!(active: false)
    patch organisation_membership_path(organisation, membership), params: { membership: { active: true }, membership_id: membership.id }
    follow_redirect!

    expect(workspace.at_css('#membership-save-status').text.squish).to eq('Zugang aktiviert.')
  end

  it 'answers a change of the own membership with the plain list and the general notice' do
    patch organisation_membership_path(organisation, admin_membership),
          params: { membership: { role_id: admin_membership.role_id }, membership_id: admin_membership.id, q: 'Anna' }

    expect(response).to redirect_to(organisation_memberships_path(organisation))
    expect(flash[:notice]).to eq(I18n.t('flash.memberships.updated'))
    expect(flash[:success]).to be_nil
  end

  it 'does not confirm a list edit as a change to another open membership' do
    patch organisation_membership_path(organisation, membership), params: { membership: { role_id: nil }, membership_id: admin_membership.id }
    follow_redirect!

    expect(workspace.at_css('#membership-save-status').text.strip).to be_empty
    expect(workspace.at_css('.members-panel').text).to include(I18n.t('flash.memberships.updated'))
  end

  it 'keeps the saved role and access in both controls when a change would remove the last admin' do
    patch organisation_membership_path(organisation, admin_membership),
          params: { membership_id: admin_membership.id, membership: { role_id: role.id, active: false } }

    expect(response).to have_http_status(:unprocessable_content)
    expect(workspace.at_css('#membership-save-status[role="alert"]').text).to include('Nicht gespeichert.', 'mindestens einen aktiven Admin')
    expect(workspace.at_css('.members-panel select[name="membership[role_id]"] option[selected]')['value']).to eq(admin_membership.role_id)
    expect(workspace.at_css('#membership_access').text).to eq('aktiv')
  end

  it 'updates database roles including memberships without an old role' do
    membership.update_column(:role_id, nil)
    patch organisation_membership_path(organisation, membership), params: { membership: { role_id: role.id } }
    expect(response).to have_http_status(:see_other)
    expect(membership.reload.role_id).to eq(role.id)
  end

  it 'rejects foreign organisation roles without changing the membership' do
    foreign_role = ActsAsTenant.without_tenant { create(:role, organisation: create(:organisation)) }
    patch organisation_membership_path(organisation, membership), params: { membership: { role_id: foreign_role.id } }
    expect(response).to have_http_status(:not_found)
    expect(membership.reload.role_id).to eq(role.id)
  end

  it 'renders validation failures in the lane with the role options still available' do
    patch organisation_membership_path(organisation, membership), params: { membership: { active: nil }, membership_id: membership.id }
    expect(response).to have_http_status(:unprocessable_content)
    expect(workspace.at_css('.members-panel [role="alert"]')).to be_present
    expect(workspace.css('.members-panel select option').map(&:text)).to include(role.title)
    expect(workspace.at_css('#membership_access').text).to eq('aktiv')
    expect(membership.reload).to be_active
  end

  it 'denies non-admin direct edits and self-removal' do
    delete organisation_membership_path(organisation, admin_membership), as: :json
    expect(response).to redirect_to(root_path)
    expect(admin_membership.reload).to be_persisted
    sign_in member
    patch organisation_membership_path(organisation, membership), params: { membership: { role_id: admin_membership.role_id } }, as: :json
    expect(response).to redirect_to(root_path)
    get organisation_memberships_path(organisation, membership_id: membership.id), as: :json
    expect(response).to redirect_to(root_path)
  end

  it 'searches names and emails and sorts by name, role and date' do
    get organisation_memberships_path(organisation), params: { q: member.email, sort: 'since', direction: 'desc' }
    expect(workspace.css('tbody .members-row').map { |row| row['id'] }).to eq(["membership_#{membership.id}"])
    get organisation_memberships_path(organisation), params: { sort: 'role' }
    expect(workspace.css('tbody .members-row').first['id']).to eq("membership_#{admin_membership.id}")
    get organisation_memberships_path(organisation), params: { sort: 'name' }
    names = workspace.css('tbody .members-name').map(&:text)
    expect(names).to eq(names.sort_by(&:downcase))
  end

  it 'offers search starting at twelve visible members' do
    9.times { create(:membership, organisation: organisation, role: role, user: create(:user)) }
    get organisation_memberships_path(organisation)
    expect(workspace.css('input[type="search"]')).to be_empty
    ActsAsTenant.with_tenant(organisation) { create(:membership, organisation: organisation, role: role, user: create(:user)) }
    get organisation_memberships_path(organisation)
    expect(workspace.css('input[type="search"]').size).to eq(1)
  end

  describe 'pending invitations' do
    def panel = workspace.at_css('.members-invitation-panel')

    it 'does not open a pending invitation for a non-admin' do
      sign_in member
      get organisation_memberships_path(organisation, invitation_id: invitation.id)

      expect(response).to have_http_status(:not_found)
      expect(response.body).not_to include(invitation.email, invitation.token)
    end

    it 'does not open an invitation from another organisation' do
      foreign = ActsAsTenant.without_tenant { create(:invitation, organisation: create(:organisation)) }
      get organisation_memberships_path(organisation, invitation_id: foreign.id)

      expect(response).to have_http_status(:not_found)
      expect(response.body).not_to include(foreign.email, foreign.token)
    end

    it 'does not open an invitation after acceptance' do
      invitation.update!(accepted_at: Time.current)
      get organisation_memberships_path(organisation, invitation_id: invitation.id)

      expect(response).to have_http_status(:not_found)
    end

    it 'lists the role and language as text and opens only the selected invitation' do
      english = create(:invitation, organisation: organisation, inviter: admin, email: 'english@example.com',
                                    role: role, locale: 'en', sent_at: 2.days.ago)
      order = { sort: 'role', direction: 'desc' }
      get organisation_memberships_path(organisation, **order, membership_id: membership.id)

      rows = workspace.css('#pending-invitations li')
      expect(rows.css('form, select, details, button')).to be_empty
      expect(rows.first.text).to include(invitation.email, 'Standardrolle', '–')
      expect(rows.last.text).to include(english.email, role.title, 'English')
      link = rows.last.at_css('[data-member-link]')
      expect(link['href']).to eq(organisation_memberships_path(organisation, **order, invitation_id: english.id))

      get link['href']
      expect(workspace.css('.members-row--selected a').map(&:text)).to eq([english.email])
      expect(workspace.css('.members-panel, .members-activity')).to be_empty
      expect(panel.at_css('.members-lane__tabs')).to be_nil
      expect(panel.text).to include(english.email)
      expect(panel.css('select option[selected]').map(&:text)).to eq([role.title, 'English'])
      expect(panel.at_css('input[name="invitation[original_role_id]"]')['value']).to eq(role.id)
      expect(panel.at_css('input[name="invitation[original_locale]"]')['value']).to eq('en')
      expect(panel.css("select[name='invitation[locale]'] option").pluck('value')).to eq(%w[de en])
      expect(workspace.at_css('.members-row--selected a')['href']).to eq(organisation_memberships_path(organisation, **order))
    end

    it 'shows no language when none was chosen or the language is no longer available' do
      [nil, 'fr'].each do |locale|
        invitation.update_column(:locale, locale)
        get organisation_memberships_path(organisation, invitation_id: invitation.id)

        expect(panel.at_css("select[name='invitation[locale]'] option[selected]").text).to eq('–')
        expect(workspace.at_css('.members-row--selected').text).to include('–')
      end
    end

    it 'reads the roles of all invitations at once' do
      roles = Array.new(3) { |index| create(:role, organisation: organisation, title: "Rolle #{index}") }
      count = lambda do
        capture_sql { get organisation_memberships_path(organisation) }.grep(/FROM "(roles|permissions)"/).size
      end

      create(:invitation, organisation: organisation, inviter: admin, role: roles[0], sent_at: 1.hour.ago)
      with_one = count.call
      create(:invitation, organisation: organisation, inviter: admin, role: roles[1], sent_at: 1.hour.ago)
      create(:invitation, organisation: organisation, inviter: admin, role: roles[2], sent_at: 1.hour.ago)

      with_three = count.call

      expect(workspace.css('#pending-invitations li').size).to eq(4)
      expect(with_three).to eq(with_one)
    end

    it 'saves both fields explicitly and keeps all other actions outside the form' do
      get organisation_memberships_path(organisation, invitation_id: invitation.id)

      form = panel.at_css('form[data-membership-draft]')
      expect(form['action']).to eq(organisation_invitation_path(organisation, invitation))
      expect(form.at_css('input[name="_method"]')['value']).to eq('patch')
      expect(form.css('select').pluck('name')).to eq(['invitation[role_id]', 'invitation[locale]'])
      expect(form.css('label').pluck('for')).to eq(form.css('select').pluck('id'))
      expect(form.css('label').map(&:text)).to eq(%w[Rolle Sprache])
      expect(form.at_css("select[name='invitation[role_id]'] option[selected]").text).to eq('Standardrolle')
      expect(form.at_css('button[type="submit"]').text.squish).to eq('Speichern')
      expect(form.at_css('button[type="reset"]').text.squish).to eq('Abbrechen')
      expect(form.css('form, [data-url]')).to be_empty
      expect(panel.at_css('[data-url]')['data-url']).to eq(copy_link_organisation_invitation_path(organisation, invitation))
      expect(panel.css('form[data-turbo-confirm]').pluck('action')).to contain_exactly(
        resend_organisation_invitation_path(organisation, invitation), organisation_invitation_path(organisation, invitation)
      )
      expect(response.body).not_to include(invitation.token)
    end

    it 'keeps list state and selection on save and resend but closes the invitation on withdrawal' do
      order = { q: 'Anna', sort: 'role', direction: 'desc' }
      selection = order.merge(invitation_id: invitation.id)
      path = organisation_memberships_path(organisation, **selection)
      get path
      panel.css('form').each do |form|
        fields = form.css('input[type="hidden"]').to_h { |input| [input['name'], input['value']] }
        expect(fields).to include(order.stringify_keys)
        expect(fields['invitation_id']).to eq(fields['_method'] == 'delete' ? nil : invitation.id)
      end

      patch organisation_invitation_path(organisation, invitation),
            params: selection.merge(invitation: { role_id: role.id, locale: 'en' })
      expect(response).to redirect_to(path)
      expect(invitation.reload).to have_attributes(role_id: role.id, locale: 'en')
      expect(ActiveJob::Base.queue_adapter.enqueued_jobs).to be_empty

      post resend_organisation_invitation_path(organisation, invitation), params: selection
      expect(response).to redirect_to(path)

      delete organisation_invitation_path(organisation, invitation), params: order
      expect(response).to redirect_to(organisation_memberships_path(organisation, **order))
    end

    it 'explains the disabled administration role once at the role field' do
      get organisation_memberships_path(organisation, invitation_id: invitation.id)

      select = panel.at_css("select[name='invitation[role_id]']")
      expect(select.css('option[disabled]').map(&:text)).to eq(['Account-Admin (nicht per Einladung)'])
      expect(select['aria-describedby']).to eq('invitation-role-refused')
      expect(workspace.css('#invitation-role-refused').map { |note| note.text.squish })
        .to eq([I18n.t('member_management.invitation_role_refused')])
      expect(panel.at_css("select[name='invitation[locale]']")['aria-describedby']).to be_nil
    end

    it 'omits the explanation when all roles can be granted' do
      allow_any_instance_of(Role).to receive(:grantable_by_invitation?).and_return(true)
      get organisation_memberships_path(organisation, invitation_id: invitation.id)

      expect(panel.at_css('#invitation-role-refused')).to be_nil
      expect(panel.at_css('select[name="invitation[role_id]"]')['aria-describedby']).to be_nil
      expect(panel.css('option[disabled]')).to be_empty
    end
  end

  # UserActivity takes the account's first organisation when none is named. For
  # a member of several organisations that is not necessarily this one.
  it 'records a change of role in this organisation, also for a member of another one' do
    ActsAsTenant.without_tenant do
      older = create(:organisation)
      create(:membership, organisation: older, user: member, role: create(:role, organisation: older), created_at: 1.year.ago)
    end
    new_role = create(:role, organisation: organisation, title: 'Projektleitung')

    patch organisation_membership_path(organisation, membership), params: { membership: { role_id: new_role.id } }

    changes = UserActivity.where(user_id: member.id, action: %w[role_removed role_assigned])
    expect(changes.pluck(:action, :organisation_id)).to contain_exactly(['role_removed', organisation.id],
                                                                        ['role_assigned', organisation.id])
  end

  it 'withdraws no invitation of another organisation' do
    foreign_invitation = ActsAsTenant.without_tenant { create(:invitation, organisation: create(:organisation)) }

    delete organisation_invitation_path(organisation, foreign_invitation)

    expect(response).to have_http_status(:not_found)
    expect(ActsAsTenant.without_tenant { Invitation.exists?(foreign_invitation.id) }).to be(true)
  end

  # The lookup goes through the policy scope: to a member who is no admin the list of
  # invitations does not exist, so the answer is that of an invitation that does not
  # exist, and nothing is withdrawn.
  it 'answers a member without the admin role 404 for withdrawing an invitation of this organisation' do
    sign_in member

    delete organisation_invitation_path(organisation, invitation)

    expect(response).to have_http_status(:not_found)
    expect(Invitation.exists?(invitation.id)).to be(true)
  end

  it 'cannot copy, resend or edit records from another organisation through this organisation' do
    foreign_invitation, foreign_membership = ActsAsTenant.without_tenant do
      foreign_org = create(:organisation)
      [create(:invitation, organisation: foreign_org), create(:membership, organisation: foreign_org)]
    end
    get copy_link_organisation_invitation_path(organisation, foreign_invitation), as: :json
    expect(response).to have_http_status(:not_found)
    expect(response.body).not_to include(foreign_invitation.token)
    sign_in admin # request specs lose the session cookie after a handled 404
    expect { post resend_organisation_invitation_path(organisation, foreign_invitation), as: :json }.not_to have_enqueued_mail(InvitationMailer, :invite_email)
    expect(response).to have_http_status(:not_found)
    sign_in admin
    patch organisation_membership_path(organisation, foreign_membership), params: { membership: { active: false } }, as: :json
    expect(response).to have_http_status(:not_found)
    expect(foreign_membership.reload).to be_active
  end

  it 'only returns the invitation URL on an authorized, non-cacheable explicit request' do
    get copy_link_organisation_invitation_path(organisation, invitation), as: :json
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body['url']).to include(invitation.token)
    expect(response.headers['Cache-Control']).to include('no-store')
    sign_in member
    get copy_link_organisation_invitation_path(organisation, invitation), as: :json
    expect(response).to have_http_status(:not_found)
    expect(response.body).not_to include(invitation.token)
  end

  it 'resends pending invitations, refreshes validity and enqueues exactly one email' do
    invitation.update!(sent_at: 1.week.ago)
    expect do
      post resend_organisation_invitation_path(organisation, invitation)
    end.to have_enqueued_mail(InvitationMailer, :invite_email).once
    expect(ActsAsTenant.with_tenant(organisation) { invitation.reload.sent_at }).to be_within(5.seconds).of(Time.current)
    expect(response).to redirect_to(organisation_memberships_path(organisation))
  end

  it 'does not resend accepted invitations or allow non-admin resends' do
    invitation.update!(accepted_at: Time.current)
    expect { post resend_organisation_invitation_path(organisation, invitation), as: :json }.not_to have_enqueued_mail(InvitationMailer, :invite_email)
    expect(response).to redirect_to(root_path)
    get copy_link_organisation_invitation_path(organisation, invitation), as: :json
    expect(response).to redirect_to(root_path)
    sign_in member
    expect { post resend_organisation_invitation_path(organisation, invitation) }.not_to have_enqueued_mail(InvitationMailer, :invite_email)
    expect(response).to have_http_status(:not_found)
  end
end
