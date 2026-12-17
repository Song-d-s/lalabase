# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Admin::SystemSettings assistant instructions', :ci_guard, type: :request do
  def update_instructions(**texts)
    patch admin_update_assistant_instructions_path, params: { assistant_instructions: texts }
  end

  context 'with an instance admin session' do
    before do
      operator = create(:beuser)
      post admin_log_in_path, params: { email: operator.email, password: operator.password }
      expect(response).to redirect_to(admin_dashboard_path)
    end

    it 'saves both languages and renders the complete texts as editable plain text' do
      de = "Nenne das Projekt.\nBeispiel: </textarea><b>Nord</b>"
      en = "Name the project.\nUse the full name."
      update_instructions(de: de, en: en)

      expect(response).to redirect_to(admin_system_settings_path)
      expect(request.filtered_parameters.fetch('assistant_instructions')).to eq('[FILTERED]')
      expect(flash[:notice]).to eq(I18n.t('flash.admin.system_settings.assistant_instructions_updated'))
      expect(SystemSetting.get(:assistant_additional_instructions_de)).to eq(de)
      expect(SystemSetting.get(:assistant_additional_instructions_en)).to eq(en)

      get admin_system_settings_path
      page = Nokogiri::HTML5(response.body)
      expect(page.at_css('meta[name="turbo-cache-control"]')['content']).to eq('no-cache')
      form = page.at_css('#assistant-instructions-settings form')
      expect(form['action']).to eq(admin_update_assistant_instructions_path)
      expect(form.at_css('textarea[name="assistant_instructions[de]"]').text).to eq(de)
      expect(form.at_css('textarea[name="assistant_instructions[en]"]').text).to eq(en)
      expect(form.css('textarea').map { |field| field['lang'] }).to eq(SystemSetting::ASSISTANT_INSTRUCTION_KEYS.keys)
    end

    it 'keeps the provider notice and a label for every chat language available in both languages' do
      %i[de en].each do |locale|
        (%w[title intro recipient btn_save] + SystemSetting::ASSISTANT_INSTRUCTION_KEYS.keys).each do |key|
          expect(I18n.t!("views.admin.system_settings.assistant_instructions.#{key}", locale: locale, fallback: false)).to be_present
        end
        expect(I18n.t!('flash.admin.system_settings.assistant_instructions_updated', locale: locale, fallback: false)).to be_present
      end
    end

    it 'clears a submitted blank, keeps the omitted language and ignores unrelated settings' do
      update_instructions(de: 'Deutsch', en: 'English')
      update_instructions(de: '', fr: 'Français', allow_registration: 'false')

      expect(SystemSetting.get(:assistant_additional_instructions_de)).to be_blank
      expect(SystemSetting.get(:assistant_additional_instructions_en)).to eq('English')
      expect(SystemSetting.get(:assistant_additional_instructions_fr)).to be_nil
      expect(SystemSetting.allow_registration?).to be(true)
    end
  end

  def expect_access_denied
    SystemSetting.set(:assistant_additional_instructions_de, 'Bestehender Hinweis')
    get admin_system_settings_path
    expect(response).to redirect_to(admin_log_in_path)
    expect(response.body).not_to include('Bestehender Hinweis')

    update_instructions(de: 'Geändert')
    expect(response).to redirect_to(admin_log_in_path)
    expect(SystemSetting.get(:assistant_additional_instructions_de)).to eq('Bestehender Hinweis')
  end

  it 'denies a visitor both read and write access' do
    expect_access_denied
  end

  it 'denies an organisation admin both read and write access' do
    organisation = create(:organisation)
    ActsAsTenant.with_tenant(organisation) do
      sign_in create(:membership, organisation: organisation, role: organisation.find_or_create_account_admin_role).user
    end
    expect_access_denied
  end
end
