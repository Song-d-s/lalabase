# frozen_string_literal: true

require 'rails_helper'

# Request spec for the deletion confirmation in Admin::UsersController#destroy.
#
# The "type the email address to confirm" gate used to exist only in the browser, in an
# inline script that Turbo broke on the second user page. The server asks it now: a DELETE
# whose email_confirmation does not match is refused. The form (since 2026-12-17 a section
# of the user page, before that a dialog) only asks for the address. The comparison is
# forgiving about whitespace and casing.
RSpec.describe 'Admin::Users#destroy email confirmation', :ci_guard, type: :request do
  let(:admin_beuser) { create(:beuser) }
  let!(:user) { create(:user, email: 'jdoe@example.com') }

  before do
    post admin_log_in_path, params: { email: admin_beuser.email, password: admin_beuser.password }
    expect(response).to redirect_to(admin_dashboard_path)
  end

  def deleted?
    ::User.find_with_deleted(user.id).deleted_at.present?
  rescue ActiveRecord::RecordNotFound
    true
  end

  context 'when the confirmation does not match' do
    it 'refuses a wrong email and keeps the account' do
      delete admin_user_path(user), params: { email_confirmation: 'someone.else@example.com' }

      expect(response).to redirect_to(admin_user_path(user))
      expect(flash[:alert]).to eq(I18n.t('flash.admin.users.email_confirmation_mismatch'))
      expect(deleted?).to be(false)
    end

    it 'refuses a missing confirmation param and keeps the account' do
      delete admin_user_path(user)

      expect(response).to redirect_to(admin_user_path(user))
      expect(deleted?).to be(false)
    end

    it 'refuses a blank confirmation and keeps the account' do
      delete admin_user_path(user), params: { email_confirmation: '   ' }

      expect(response).to redirect_to(admin_user_path(user))
      expect(deleted?).to be(false)
    end

    # A blank stored email must not turn into a free pass via "'' == ''".
    it 'refuses a blank confirmation even when the stored email is blank' do
      user.update_columns(email: '')

      delete admin_user_path(user), params: { email_confirmation: '' }

      expect(response).to redirect_to(admin_user_path(user))
      expect(deleted?).to be(false)
    end
  end

  context 'when the confirmation matches' do
    it 'deletes the account on an exact match' do
      delete admin_user_path(user), params: { email_confirmation: 'jdoe@example.com' }

      expect(response).to redirect_to(admin_users_path)
      expect(deleted?).to be(true)
    end

    it 'tolerates surrounding whitespace and casing' do
      delete admin_user_path(user), params: { email_confirmation: "  JDoe@Example.COM \n" }

      expect(response).to redirect_to(admin_users_path)
      expect(deleted?).to be(true)
    end
  end
end
