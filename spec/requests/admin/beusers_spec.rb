# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Admin: beusers', type: :request do
  let(:beuser) { create(:beuser) } # factory: role 'admin', active

  before do
    post admin_log_in_path, params: { email: beuser.email, password: beuser.password }
    expect(response).to redirect_to(admin_dashboard_path)
  end

  let(:frame) { { 'Turbo-Frame' => Admin::DirectoryHelper::DIRECTORY_FRAME } }

  def page
    Nokogiri::HTML(response.body)
  end

  def row(beuser)
    page.at_css("tr[data-id='#{beuser.id}']")
  end

  describe 'the list' do
    it 'names each account with its role, its state and the one that is signed in' do
      nameless = create(:beuser, firstname: nil, lastname: '', email: 'nameless@example.com', active: false, role: 'user')

      get admin_beusers_path

      expect(response).to have_http_status(:ok)
      expect(row(beuser).at_css('.dir-link').text).to include(I18n.t('admin.beusers.directory.you'))
      expect(row(nameless).at_css('.dir-link').text.squish).to eq('NE nameless@example.com')
      expect(row(nameless).at_css('[data-column=status]').text).to eq(I18n.t('views.common.inactive'))
      expect(row(nameless).to_h).to include('data-filter-role' => 'user', 'data-filter-status' => 'inactive')
      expect(page.at_css('#dir-count').text).to eq('2')
    end

    %w[de en].each do |locale|
      it "has every text in #{locale}" do
        I18n.with_locale(locale) { get admin_beusers_path }
        expect(response.body).not_to match(/translation[ _]missing/i)
      end
    end
  end

  describe 'the panel' do
    it 'answers the frame without the shell and a tab of its own with it' do
      get edit_admin_beuser_path(beuser), headers: frame
      expect(page.at_css('#dir-panel')).to be_present
      expect(page.at_css('.admin-directory')).to be_nil

      get edit_admin_beuser_path(beuser)
      expect(page.at_css('.admin-directory')['data-standalone']).to eq('true')
    end

    it 'offers no way to delete the account that is signed in, but any other' do
      get edit_admin_beuser_path(beuser), headers: frame
      expect(page.css('#beuser-delete, [form=beuser-delete]')).to be_empty

      get edit_admin_beuser_path(create(:beuser)), headers: frame
      expect(page.css('#beuser-delete, [form=beuser-delete]').size).to eq(2)
      expect(page.at_css('#beuser-delete')['data-turbo-confirm']).to be_present
    end

    it 'saves and brings the row of the list along' do
      other = create(:beuser, firstname: 'Ada', lastname: 'Reh')

      patch admin_beuser_path(other), params: { beuser: { lastname: 'Voss', active: '0' } }, headers: frame

      expect(response).to have_http_status(:ok)
      expect(other.reload).to have_attributes(lastname: 'Voss', active: false)
      new_row = page.at_css('template tr')
      expect(new_row['data-id']).to eq(other.id)
      expect(new_row.at_css('.dir-link').text).to include('Ada Voss')
      expect(page.at_css('#dir-saveStatus').text).to eq(I18n.t('admin.directory.saved'))
    end

    it 'keeps the saved name in the head and sends no row when it could not save' do
      patch admin_beuser_path(beuser), params: { beuser: { firstname: 'Typed', role: 'user' } }, headers: frame

      expect(response).to have_http_status(:unprocessable_content)
      expect(page.at_css('#dir-errors').text).to include(I18n.t('activerecord.errors.models.beuser.last_active_admin'))
      expect(page.at_css('#dir-name').text).not_to include('Typed')
      expect(page.at_css('#beuser_firstname')['value']).to eq('Typed')
      expect(page.at_css('#beuser_firstname')['data-original']).to eq(beuser.firstname.to_s)
      expect(page.at_css('template')).to be_nil
    end
  end

  describe 'the forms of their own' do
    it 'draws the new account and the new password' do
      get new_admin_beuser_path
      expect(page.css('.admin-sheet form input[name="beuser[password]"]').size).to eq(1)
      expect(response.body).not_to match(/translation[ _]missing/i)

      get edit_password_admin_beuser_path(beuser)
      expect(page.at_css('.admin-sheet form')['action']).to eq(update_password_admin_beuser_path(beuser))
      expect(response.body).not_to match(/translation[ _]missing/i)
    end
  end

  describe 'DELETE /admin/beusers/:id' do
    # The id is the same row in any letter case; the old guard compared the raw
    # param as a string and only held for the lowercase spelling.
    it 'refuses to delete the signed-in beuser, whatever the case of the id' do
      expect { delete admin_beuser_path(beuser.id.upcase) }.not_to change(Beuser, :count)

      expect(response).to redirect_to(admin_beusers_path)
      expect(flash[:alert]).to eq(I18n.t('flash.admin.beusers.cannot_delete_self'))
    end

    it 'deletes another beuser' do
      other = create(:beuser)

      expect { delete admin_beuser_path(other) }.to change(Beuser, :count).by(-1)
      expect(response).to redirect_to(admin_beusers_path)
    end
  end

  describe 'POST /admin/beusers/:id/update_password' do
    it 'refuses a password below the Devise floor' do
      short = 'x' * (Devise.password_length.min - 1)
      original = beuser.password

      post update_password_admin_beuser_path(beuser),
           params: { beuser: { password: short, password_confirmation: short } }

      expect(beuser.reload.authenticate(short)).to be(false)
      expect(beuser.authenticate(original)).to be_truthy
      # Turbo drops a 200 answer to a form submission; only 422 shows the error.
      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe 'POST /admin/beusers' do
    it 'refuses a password below the Devise floor with a form Turbo renders' do
      short = 'x' * (Devise.password_length.min - 1)

      expect do
        post admin_beusers_path, params: { beuser: { role: 'admin', active: '1', email: 'short@example.com',
                                                     password: short, password_confirmation: short } }
      end.not_to change(Beuser, :count)
      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe 'PATCH /admin/beusers/:id' do
    it 'refuses to demote the last active admin and says why' do
      patch admin_beuser_path(beuser), params: { beuser: { role: 'user' } }

      expect(beuser.reload.role).to eq('admin')
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include(CGI.escapeHTML(I18n.t('activerecord.errors.models.beuser.last_active_admin')))
    end

    it 'demotes an admin while another active admin remains' do
      other = create(:beuser)

      patch admin_beuser_path(other), params: { beuser: { role: 'user' } }

      expect(other.reload.role).to eq('user')
      expect(response).to redirect_to(admin_beusers_path)
    end
  end

  describe 'an unknown id' do
    let(:unknown) { SecureRandom.uuid }

    it 'answers 404 on every member action' do
      get edit_admin_beuser_path(unknown)
      expect(response).to have_http_status(:not_found)

      patch admin_beuser_path(unknown), params: { beuser: { firstname: 'X' } }
      expect(response).to have_http_status(:not_found)

      get edit_password_admin_beuser_path(unknown)
      expect(response).to have_http_status(:not_found)

      post update_password_admin_beuser_path(unknown), params: { beuser: { password: 'x', password_confirmation: 'x' } }
      expect(response).to have_http_status(:not_found)
    end
  end
end
