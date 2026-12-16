# frozen_string_literal: true

require 'rails_helper'

# What:  the membership shows the handover request beside its explanation and
#        reminds the admin in the removal confirmation while the member has access.
# Why:   nothing the admin sees depends on whether the member has conversations.
# How:   requests of signed-in people. Pages are compared after normalising only what
#        differs between two requests in one state (measured first), and every refusal
#        stands beside a request that gets through.
RSpec.describe 'Handing over before leaving, on the members page', :ci_guard, type: :request do
  let(:organisation) { create(:organisation, name: 'Nord GmbH') }
  let(:other_organisation) { create(:organisation, name: 'Süd GmbH') }
  let(:admin_role) { in_org { create(:admin_role, organisation: organisation) } }
  let(:member_role) { in_org { create(:role, organisation: organisation) } }

  # The account admin who asks.
  let!(:ada) { person('Ada', 'Admin', admin_role) }
  # A member who will take part in conversations.
  let!(:ben) { person('Ben', 'Berg', member_role) }
  # A second account admin, who starts the conversations of the examples.
  let!(:eva) { person('Eva', 'Erst', admin_role) }
  # A member without any conversation.
  let!(:cleo) { person('Cleo', 'Clausen', member_role) }
  # A guest.
  let!(:gus) { person('Gus', 'Gast', Role.guest_for(organisation)) }
  # A deactivated member.
  let!(:dirk) { person('Dirk', 'Dunkel', member_role, active: false) }
  # A member of another organisation only.
  let!(:olga) do
    user = create(:user, first_name: 'Olga', last_name: 'Ost')
    ActsAsTenant.with_tenant(other_organisation) do
      create(:membership, user: user, organisation: other_organisation,
                          role: create(:role, organisation: other_organisation), active: true)
    end
    user
  end

  before { Prosopite.pause } # the layout's render path repeats reads that are not this page's
  after do
    Prosopite.resume
    ActsAsTenant.current_tenant = nil
  end

  def in_org(org = organisation, &) = ActsAsTenant.with_tenant(org, &)

  def person(first_name, last_name, role, active: true)
    user = create(:user, first_name: first_name, last_name: last_name)
    in_org { create(:membership, user: user, organisation: organisation, role: role, active: active) }
    user
  end

  def membership_of(user, org = organisation)
    in_org(org) { Membership.find_by!(user_id: user.id, organisation_id: org.id) }
  end

  def members_page(**query) = organisation_memberships_path(organisation, **query)
  def page = Nokogiri::HTML(response.body)
  def sentence(user, locale = :de) = I18n.t('member_management.handover_first', name: user.full_name, locale: locale)

  # Conversations in which the member takes part, started by Eva.
  def give_conversations(user, count: 5)
    in_org do
      count.times do |number|
        result = Actors::StartConversation.call(
          organisation: organisation, current_user: eva,
          params: { title: "Rückfrage #{number}", body: 'Bitte prüfen.', recipient_ids: [user.id] }
        )
        raise result.errors.to_s unless result.success?
      end
    end
  end

  # What differs between two answers in one state (measured): the request forgery
  # tokens, the nonces of the scripts and the moment the session ends, which moves
  # with the second of the request. Nothing else is touched.
  def normalised(body)
    body.gsub(/(name="authenticity_token" value=")[^"]+"/, '\1TOKEN"')
        .gsub(/(data-session-timeout-expires-at-value=")[^"]+"/, '\1MOMENT"')
        .gsub(/(name="csrf-token" content=")[^"]+"/, '\1TOKEN"')
        .gsub(/nonce="[^"]+"/, 'nonce="NONCE"')
  end

  def handover_requests = in_org { Notification.where(event_type: 'system_message').count }

  describe 'the handover reminder' do
    def remove_confirmation
      page.at_css('.members-panel input[name="_method"][value="delete"]').ancestors('form').first['data-turbo-confirm']
    end

    def remove_question(user, locale = :de)
      I18n.t('member_management.confirm_remove', name: user.full_name, organisation: organisation.name, locale: locale)
    end

    it 'shows the reminder in the membership and the removal confirmation in both languages' do
      sign_in ada
      %i[de en].each do |locale|
        get members_page(membership_id: membership_of(ben).id, locale: locale)

        expect(response).to have_http_status(:ok)
        expect(page.css('.members-row form, .members-row .more-menu')).to be_empty
        expect(remove_confirmation).to eq("#{remove_question(ben, locale)} #{sentence(ben, locale)}")
        expect(page.css('.members-panel [data-handover-first]').map { |line| line.text.strip }).to eq([sentence(ben, locale)])
      end
    end

    it 'uses the preferred name in the reminder and the full name in the removal confirmation' do
      ada.update!(preferences: { 'name_display' => 'initial_last' })
      sign_in ada
      get members_page(membership_id: membership_of(ben).id)

      shown = I18n.t('member_management.handover_first', name: ben.display_name(mode: 'initial_last'))
      expect(page.css('.members-panel [data-handover-first]').map { |line| line.text.strip }).to eq([shown])
      expect(remove_confirmation).to eq("#{remove_question(ben)} #{sentence(ben)}")
    end

    it 'omits the reminder for a blocked member who cannot hand over' do
      sign_in ada
      get members_page(membership_id: membership_of(dirk).id)

      expect(remove_confirmation).to eq(remove_question(dirk))
      expect(page.css('.members-panel [data-handover-first]')).to be_empty
      expect(page.at_css('.members-panel').text).to include(I18n.t('member_management.blocked_hint', name: dirk.full_name))
    end

    it 'reminds the admin for all other active members, whatever they take part in' do
      give_conversations(ben)
      sign_in ada

      [ben, cleo, gus].each do |member|
        get members_page(membership_id: membership_of(member).id)
        expect(remove_confirmation).to end_with(sentence(member)), "no sentence for #{member.first_name}"
      end
    end

    it 'leaves the page the same for a member with no conversation and with five' do
      sign_in ada
      get members_page(membership_id: membership_of(ben).id)
      expect(page.css('.members-panel [data-handover-first]').map { |line| line.text.strip }).to eq([sentence(ben)])
      first = response.body
      get members_page(membership_id: membership_of(ben).id)
      expect(normalised(response.body)).to eq(normalised(first)) # two answers in one state

      give_conversations(ben)
      get members_page(membership_id: membership_of(ben).id)

      expect(response).to have_http_status(:ok)
      expect(normalised(response.body)).to eq(normalised(first))
    end
  end

  describe 'requesting a handover in the membership' do
    def request_entry(user)
      path = organisation_membership_handover_request_path(organisation, membership_of(user))
      page.at_css(".members-panel form[action='#{path}']")
    end

    it 'offers a confirmed request only for another active member and never in a row or activity log' do
      give_conversations(ben)
      sign_in ada
      get members_page
      expect(page.css('.members-row form')).to be_empty

      [ben, cleo, gus].each do |member|
        get members_page(membership_id: membership_of(member).id)
        form = request_entry(member)
        expect(form.at_css('button').text.strip).to eq(I18n.t('member_management.request_handover'))
        expect(form.at_css('button .bi-send')).to be_nil
        expect(form['data-turbo-confirm']).to eq(I18n.t('member_management.confirm_handover', name: member.full_name))
      end

      [ada, dirk].each do |member|
        get members_page(membership_id: membership_of(member).id)
        expect(page.at_css('.members-panel')).to be_present
        expect(page.css('.members-panel [data-handover-first]')).to be_empty
        expect(request_entry(member)).to be_nil
      end

      get members_page(user_id: ben.id)
      expect(page.at_css('.members-activity')).to be_present
      expect(response.body).not_to include(organisation_membership_handover_request_path(organisation, membership_of(ben)))
    end

    it 'gives one answer for a member, a guest, somebody with and somebody without conversations' do
      give_conversations(ben)
      sign_in ada
      answers = [ben, cleo, gus, ben].map do |member|
        post organisation_membership_handover_request_path(organisation, membership_of(member))
        [response.status, response.location, flash[:notice]&.sub(member.full_name, 'NAME'), flash[:alert]]
      end

      expect(answers.uniq).to eq([[303, "http://www.example.com#{members_page}",
                                   I18n.t('member_management.handover_requested', name: 'NAME'), nil]])
      follow_redirect!
      expect(page.at_css('#members_workspace [role=status]').text.strip)
        .to eq(I18n.t('member_management.handover_requested', name: ben.full_name))
      # One row each: the second request of the day for Ben is the same answer and no row.
      expect(handover_requests).to eq(3)
    end

    it 'names the member in the notice as the viewer reads names' do
      ada.update!(preferences: { 'name_display' => 'initial_last' })
      sign_in ada
      post organisation_membership_handover_request_path(organisation, membership_of(ben))

      expect(response).to have_http_status(:see_other)
      expect(flash[:notice])
        .to eq(I18n.t('member_management.handover_requested', name: ben.display_name(mode: 'initial_last')))
    end

    it 'keeps search, sort, the selected member and activity filters, and shows only my own request' do
      state = { q: 'Berg', sort: 'name', direction: 'desc', membership_id: membership_of(ben).id,
                status: 'failed', category: 'auth', page: '2', items: '10' }
      sign_in ada
      get members_page(**state)
      form = request_entry(ben)
      sent = form.css('input[type=hidden]').to_h { |input| [input['name'], input['value']] }.except('authenticity_token')

      post form['action'], params: sent

      expect(response).to have_http_status(:see_other)
      expect(response.location).to eq("http://www.example.com#{members_page(**state)}")
      follow_redirect!
      expect(page.at_css('.members-panel').text).to include(I18n.t('member_management.handover_today'))
      expect(request_entry(ben)).to be_nil

      sign_in eva
      get members_page(**state)
      expect(page.at_css('.members-panel').text).not_to include(I18n.t('member_management.handover_today'))
      expect(request_entry(ben)).to be_present
    end

    it 'does not carry a different member or their filters into the redirect' do
      sign_in ada
      post organisation_membership_handover_request_path(organisation, membership_of(ben)),
           params: { membership_id: membership_of(cleo).id, status: 'failed', page: '2', sort: 'role' }

      expect(response).to redirect_to(members_page(sort: 'role'))
    end

    # Text values only: a list or a hash in the body is no state of the list and stays
    # out of the address the answer leads to.
    it 'leads back without a value of the list state that is no text' do
      sign_in ada
      post organisation_membership_handover_request_path(organisation, membership_of(ben)),
           params: { q: %w[Berg Moos], sort: { by: 'name' }, direction: 'desc' }

      expect(response).to have_http_status(:see_other)
      expect(response.location).to eq("http://www.example.com#{members_page(direction: 'desc')}")
    end

    # Only the actor's refusal is the page's: anything else that went wrong is a 500
    # whose text stays in the log, never "not allowed".
    it 'answers an unexpected failure of the actor with a 500 and no refusal, beside a request that passes' do
      sign_in ada
      post organisation_membership_handover_request_path(organisation, membership_of(cleo))
      expect(response).to have_http_status(:see_other)

      failed = Actors::BaseActor::Result.new(success: false, errors: ['Kaputt-Gnu'], code: :internal_error)
      allow(Actors::RequestConversationHandover).to receive(:call).and_return(failed)
      post organisation_membership_handover_request_path(organisation, membership_of(ben))

      expect(response).to have_http_status(:internal_server_error)
      expect(flash[:alert]).to be_nil
      expect(response.body).not_to include('Kaputt-Gnu')

      # The actor's own refusal (it asks the policy again) is the page's refusal.
      refused = Actors::BaseActor::Result.new(success: false, errors: ['Kaputt-Gnu'], code: :forbidden)
      allow(Actors::RequestConversationHandover).to receive(:call).and_return(refused)
      post organisation_membership_handover_request_path(organisation, membership_of(ben))

      expect(response).to have_http_status(:found)
      expect(flash[:alert]).to eq(I18n.t('shared.errors.not_authorized'))
    end

    it 'refuses a non-admin, oneself, a deactivated member and another organisation, writing nothing' do
      sign_in ada
      post organisation_membership_handover_request_path(organisation, membership_of(cleo))
      expect(response).to have_http_status(:see_other)
      expect(handover_requests).to eq(1) # the same door writes for an admin and an active member

      # Ben works in a project, so he sees the admins (MembershipPolicy::Scope): his refusal is the
      # policy's, as for the other writes of the page, not the 404 of a membership he cannot see.
      in_org do
        project = create(:project, organisation: organisation)
        create(:project_permission, user: ben, project: project, tickets_access: 'read_write')
      end
      refusals = {
        'a non-admin' => [ben, -> { post organisation_membership_handover_request_path(organisation, membership_of(ada)) }],
        'oneself' => [ada, -> { post organisation_membership_handover_request_path(organisation, membership_of(ada)) }],
        'a deactivated member' => [ada, -> { post organisation_membership_handover_request_path(organisation, membership_of(dirk)) }],
        'another organisation' => [ada, lambda {
          post organisation_membership_handover_request_path(organisation, membership_of(olga, other_organisation))
        }]
      }
      refusals.each do |name, (user, request)|
        sign_in user
        request.call
        if name == 'another organisation'
          expect(response).to have_http_status(:not_found), name
        else
          expect(response).to have_http_status(:found), name
          expect(flash[:alert]).to eq(I18n.t('shared.errors.not_authorized')), name
        end
        expect(handover_requests).to eq(1), name
      end
    end
  end
end
