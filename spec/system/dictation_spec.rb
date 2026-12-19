# frozen_string_literal: true

require 'rails_helper'

# What:  somebody clicks the microphone, speaks, and the words appear in the field
#        while they do, at each of the four places that have the button.
# Type:  System spec, a Chrome whose microphone hears a beep, a real cable connection
#        and a real WebSocket to a service on this machine (FakeSpeechService), which
#        answers with the words of the example. Nothing of our own is stubbed.
# Why:   the parts have specs of their own. Whether they fit is decided in the browser:
#        the audio thread that loads its file by an address, the rate of the
#        microphone against the rate of the service, the caret of a rich text editor,
#        and a form that must not be sent without the last words.
# Every person and text here is invented.
RSpec.describe 'Dictating into a field', :ci_guard, type: :system do
  let(:organisation) { create(:organisation, name: 'Nord GmbH', ai_enabled: true) }
  let(:ada) { create(:user, first_name: 'Ada', last_name: 'Autorin') }
  let(:ben) { create(:user, first_name: 'Ben', last_name: 'Leser') }
  let(:service) { FakeSpeechService.new(words: ['Guten', ' Morgen', ' Ben'], **manner) }
  let(:manner) { {} }

  # The microphone, the service and the last words take their time, one after the other.
  around { |example| Capybara.using_wait_time(10) { example.run } }

  before do
    driven_by :selenium_chrome_headless_microphone
    Prosopite.pause
    stub_const('Lalabase::Speech::MistralProtocol::ADDRESS', service.address)
    create(:ai_credential, :speech)
    ActsAsTenant.current_tenant = organisation
    create(:membership, user: ada, organisation: organisation, role: create(:admin_role, organisation: organisation))
    create(:membership, user: ben, organisation: organisation, role: create(:role, organisation: organisation))
    sign_in ada
    # The yes to the service is kept by the browser; every example starts without one.
    visit '/up'
    page.execute_script('window.localStorage.clear()')
  end

  after do
    page.execute_script('window.dispatchEvent(new Event("pagehide"))')
    service.stop
    ActsAsTenant.current_tenant = nil
    Prosopite.resume
  end

  def sentence(key, **) = I18n.t("components.dictation.#{key}", **, raise: true)
  # The service as the page names it: the address is the one of this machine here.
  def provider = 'Mistral (EU) (127.0.0.1)'
  def microphone = find('button[data-neo-dictation-target="button"]')
  def line = find('[data-neo-dictation-target="line"]')
  def idle = have_css('button[data-neo-dictation-target="button"][data-state="idle"]')
  def listening = have_css('button[data-neo-dictation-target="button"][data-state="listening"]')

  # The first click asks, the second is the yes.
  def start_dictating
    microphone.click
    click_button sentence('consent.start')
    expect(page).to listening
  end

  def open_conversation
    result = Actors::StartConversation.call(organisation: organisation, current_user: ben,
                                            params: { body: 'Hello Ada', recipient_ids: [ada.id] })
    visit organisation_conversation_path(organisation, result.resource)
    expect(page).to have_css('#conversation_reply')
    result.resource
  end

  # Written once the dictation is over, behind the last word the page gets.
  def booked_usage
    page.document.synchronize { AiUsage.last or raise Capybara::ExpectationNotMet, 'nothing is booked' }
  end

  def messages_of(conversation)
    ConversationPost.where(conversation_id: conversation.id).in_order.map { |post| post.content.to_plain_text }
  end

  describe 'in the reply field of a conversation' do
    it 'names the service first, writes while somebody speaks, and is over after a second click' do
      open_conversation
      microphone.click
      expect(page).to have_text(sentence('consent.text', provider: provider))
      expect(service.requests).to eq([])

      click_button sentence('consent.start')
      expect(page).to have_field('conversation_reply', with: 'Guten Morgen Ben')
      expect(page).to listening
      expect(line.text).to eq(sentence('recording', provider: provider))

      microphone.click
      expect(page).to idle
      expect(page).to have_no_css('[data-neo-dictation-target="line"]')
      expect(page).to have_field('conversation_reply', with: 'Guten Morgen Ben')
      # It heard the beep of the microphone, at the rate it listens at.
      samples = service.audio.unpack('s<*')
      expect(samples.map(&:abs).max).to be > 1000
      expect(samples.size / 16_000.0).to be_between(0.3, 20)
      expect(booked_usage).to have_attributes(action: 'dictation', user: ada, organisation: organisation, tokens_used: 0)
    end

    it 'asks nothing the second time, and writes behind what stands there, at the caret' do
      open_conversation
      page.execute_script("window.localStorage.setItem('lalabase.dictation.recipient', arguments[0])",
                          Lalabase::Llm::Factory.speech_recipient(organisation).key)
      field = find_by_id('conversation_reply')
      field.send_keys('Ja!Danke')
      field.send_keys(*([:arrow_left] * 5))

      microphone.click
      expect(page).to have_field('conversation_reply', with: 'Ja! Guten Morgen BenDanke')
      microphone.click

      expect(page).to have_field('conversation_reply', with: 'Ja! Guten Morgen Ben Danke')
    end

    context 'when the service gives every word at the end' do
      let(:manner) { { slow: true } }

      it 'waits for the last words before it sends' do
        conversation = open_conversation
        start_dictating
        find_by_id('conversation_reply').send_keys('Kurz:')
        click_button I18n.t('views.organisations.conversations.composer.submit')

        expect(page).to have_css('#conversation_posts', text: 'Kurz: Guten Morgen Ben')
        expect(messages_of(conversation)).to eq(['Hello Ada', 'Kurz: Guten Morgen Ben'])
        expect(page).to have_field('conversation_reply', with: '')
      end

      it 'translates with the last words, not without them' do
        translator = instance_double(Lalabase::Llm::OpenAiProvider, billing_credential: nil, provider_name: 'openai')
        allow(translator).to receive(:chat) { |messages:, **| { content: "[en] #{messages.last.fetch(:content)}", stop_reason: 'stop', token_usage: {} } }
        allow(Lalabase::Llm::Factory).to receive(:for_feature).and_call_original
        allow(Lalabase::Llm::Factory).to receive(:for_feature).with(:draft_translation, anything).and_return(translator)
        allow(Lalabase::Llm::UsageTracking).to receive(:record)
        organisation.update!(ai_package: create(:ai_package, :with_tiers), ai_package_tier_key: 'fast')
        open_conversation
        start_dictating
        find('[data-neo-translate-target="button"]').click

        expect(page).to have_field('conversation_reply', with: '[en] Guten Morgen Ben')
        expect(page).to idle
      end
    end

    context 'when the service hangs up' do
      let(:manner) { { hang_up_after: 5 } }

      it 'says why it ended, and keeps the words it has' do
        open_conversation
        microphone.click
        click_button sentence('consent.start')

        expect(page).to have_css('[data-neo-dictation-target="line"]', text: sentence('endings.failed'))
        expect(page).to idle
        expect(page).to have_field('conversation_reply', with: 'Guten Morgen Ben')
      end
    end

    it 'says that the browser may not use the microphone, and calls no service' do
      open_conversation
      page.execute_script("navigator.mediaDevices.getUserMedia = () => Promise.reject(new DOMException('no', 'NotAllowedError'))")
      microphone.click
      click_button sentence('consent.start')

      expect(page).to have_css('[data-neo-dictation-target="line"]', text: sentence('endings.microphone_denied'))
      expect(service.requests).to eq([])
    end

    it 'closes the microphone when somebody leaves the page' do
      open_conversation
      page.execute_script(<<~JS)
        const open = navigator.mediaDevices.getUserMedia.bind(navigator.mediaDevices)
        navigator.mediaDevices.getUserMedia = async (wish) => (window.heardBy = await open(wish))
      JS
      start_dictating
      expect(page.evaluate_script('window.heardBy.getTracks()[0].readyState')).to eq('live')
      page.execute_script('Turbo.visit(arguments[0])', organisation_conversations_path(organisation))
      expect(page).to have_no_css('#conversation_reply')

      expect(page.evaluate_script('window.heardBy.getTracks()[0].readyState')).to eq('ended')
      expect(Dictations::Slots.take(ada.id)).to be(true)
      Dictations::Slots.release(ada.id)
    end

    it 'says why where the organisation has no speech recognition' do
      AiCredential.for_speech.update_all(enabled: false)
      open_conversation
      microphone.click

      expect(page).to have_text(sentence('unavailable.intro'))
      expect(page).to have_text(Lalabase::Llm::FeatureRegistry.unavailable_hint(organisation.ai_available_for?(:dictation), organisation))
      expect(page).to have_link(sentence('unavailable.link'))
    end
  end

  describe 'in the form above the organisations' do
    let(:south) { create(:organisation, name: 'Suedhang AG', ai_enabled: true) }

    before do
      ActsAsTenant.with_tenant(south) do
        [ada, ben].each { |user| create(:membership, user: user, organisation: south, role: create(:role, organisation: south)) }
      end
    end

    def part_of(organisation)
      have_css("[data-neo-dictation-target='source'][data-organisation='#{organisation.id}']", visible: :all)
    end

    it 'ends when another organisation is chosen, and is booked to the one it was started for' do
      visit all_conversations_path(new: 'conversation')
      microphone.click
      expect(page).to have_css('[data-neo-dictation-target="line"]', text: sentence('endings.missing_organisation'))

      select 'Nord GmbH', from: 'conversation_in'
      expect(page).to part_of(organisation)
      start_dictating
      expect(page).to have_field('conversation_body', with: 'Guten Morgen Ben')
      select 'Suedhang AG', from: 'conversation_in'

      expect(page).to part_of(south)
      expect(page).to idle
      expect(page).to have_field('conversation_body', with: 'Guten Morgen Ben')
      expect(booked_usage).to have_attributes(organisation: organisation, user: ada)
    end
  end

  describe 'in the assistant' do
    before do
      organisation.update!(assistant_enabled: true)
      create(:permission, role: ada.memberships.first.role, category: 'assistant', action: 'use_assistant', allowed: true)
      organisation.update!(ai_package: create(:ai_package, :with_tiers), ai_package_tier_key: 'fast')
    end

    it 'writes the question into the empty field, and "send" appears with it' do
      visit organisation_root_path(organisation)
      find_by_id('assistant-panel-trigger').click
      within('#assistant_panel') do
        expect(page).to have_no_css('[data-neo-chat-composer-target="send"]')
        start_dictating
        expect(page).to have_field(I18n.t('views.organisations.chats.composer.message_label'), with: 'Guten Morgen Ben')
        expect(page).to have_css('[data-neo-chat-composer-target="send"]')
      end
    end
  end

  describe 'where the text is a rich text' do
    let(:project) { create(:project, organisation: organisation) }

    it 'writes the description of a new ticket, in front of what stands behind the caret' do
      visit organisation_project_tickets_path(organisation, project)
      page.execute_script("document.getElementById('writing_surface').src = arguments[0]", new_organisation_project_ticket_path(organisation, project))
      fill_in 'ticket[title]', with: 'Heizung'
      editor = find('lexxy-editor [contenteditable="true"]')
      editor.send_keys('Danke')
      editor.send_keys(*([:arrow_left] * 5))

      start_dictating
      expect(page).to have_css('lexxy-editor', text: 'Guten Morgen BenDanke')
      within('.writing-surface__actions') { click_button I18n.t('views.organisations.tickets.writing_surface.save') }

      expect(page).to have_no_css('.writing-surface')
      expect(Ticket.last.content.to_plain_text).to eq('Guten Morgen Ben Danke')
    end

    it 'writes a comment nobody has touched yet' do
      ticket = create(:ticket, project: project, organisation: organisation, creator: ada)
      visit organisation_project_tickets_path(organisation, project, ticket_id: ticket.id)
      within("#new-post-composer-#{ticket.id}") do
        click_button I18n.t('views.organisations.posts.form.write_comment')
        start_dictating
        expect(page).to have_css('lexxy-editor', text: 'Guten Morgen Ben')
        click_button I18n.t('views.organisations.posts.form.send')
      end

      # Sent: the form is a closed line again.
      expect(page).to have_button(I18n.t('views.organisations.posts.form.write_comment'))
      expect(page).to have_text('Guten Morgen Ben')
      expect(ticket.posts.last.content.to_plain_text).to eq('Guten Morgen Ben')
    end
  end
end
