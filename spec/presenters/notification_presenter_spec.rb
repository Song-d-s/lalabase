# frozen_string_literal: true

require 'rails_helper'

# NotificationPresenter words a row for the places without a component: the
# cockpit, the mails, the token inbox. A row about a conversation is worded by
# its event: the conversation's title is for the people in it and stands in no
# title, no message and no fallback.
RSpec.describe NotificationPresenter do
  let(:organisation) { create(:organisation) }
  let(:recipient) { create(:user, organisation: organisation) }
  let(:author) { create(:user, organisation: organisation, first_name: 'Nina', last_name: 'Beispiel') }

  before { ActsAsTenant.current_tenant = organisation }
  after { ActsAsTenant.current_tenant = nil }

  describe '#action_label' do
    def label(payload, type: 'Ticket')
      described_class.new(Notification.new(notifiable_type: type, payload: payload)).action_label
    end

    it "names the event as the activity feed does, in the reader's language" do
      expect(label({ 'action' => 'moved' })).to eq(I18n.t('activities.ticket.moved', locale: :de))
      expect(I18n.with_locale(:en) { label({ 'action' => 'moved' }) }).to eq(I18n.t('activities.ticket.moved', locale: :en))
      expect(I18n.t('activities.ticket.moved', locale: :de)).not_to eq(I18n.t('activities.ticket.moved', locale: :en))
    end

    it 'reads the name under the type of the row' do
      expect(label({ 'action' => 'tickets_bulk_moved' }, type: 'Project'))
        .to eq(I18n.t('activities.project.tickets_bulk_moved', locale: :de))
      expect(label({ 'action' => 'tickets_bulk_moved' })).to be_nil
    end

    it 'is nil where the feed has no name for the event' do
      expect(label({ 'action' => 'no_such_event' })).to be_nil
      expect(label({})).to be_nil
    end
  end

  describe 'a row about a conversation' do
    it 'has texts that take no subject in either language' do
      keys = %w[notifications.titles.conversation_posted notifications.messages.conversation_posted
                notifications.messages.conversation_posted_grouped
                views.organisations.notifications.event_short.conversation_posted]
      %i[de en].each do |locale|
        keys.each do |key|
          text = I18n.t(key, locale: locale, default: nil)
          expect(text).to be_a(String), "#{locale}.#{key} is missing"
          expect(text).not_to match(/%\{(?:notifiable|title)\}/)
        end
      end
    end

    it 'names neither the conversation title nor the conversation in its title, message and fallback' do
      row, conversation = conversation_notification_row(organisation: organisation, recipient: recipient, author: author)

      expect(row).to be_persisted
      expect(row.notifiable).to eq(conversation)
      expect(conversation.title).to eq('Budget Nord GmbH')

      expected_message = I18n.t('notifications.messages.conversation_posted', actor: 'Nina Beispiel')
      expected_grouped = I18n.t('notifications.messages.conversation_posted_grouped', count: 3, actor: 'Nina Beispiel')
      title = described_class.new(row).title
      message = described_class.new(row).message
      grouped_message = described_class.new(row.dup.tap { |copy| copy.group_count = 3 }).message
      # The fallback stands where the message cannot be worded.
      allow(I18n).to receive(:t).and_call_original
      allow(I18n).to receive(:t).with('notifications.messages.conversation_posted', any_args).and_raise(StandardError)
      fallback = described_class.new(row).message

      expect(title).to eq(I18n.t('notifications.titles.conversation_posted'))
      expect(message).to eq(expected_message)
      expect(grouped_message).to eq(expected_grouped)
      expect(fallback).to include('Nina Beispiel')
      [title, message, grouped_message, fallback].each do |text|
        expect_no_trace_of_conversation(text, conversation)
      end
    end
  end
end
