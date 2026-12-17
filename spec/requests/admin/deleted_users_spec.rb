# frozen_string_literal: true

require 'rails_helper'

# GET /admin/users/deleted: the erased accounts, with what their UserDeletion kept.
RSpec.describe 'Admin: deleted users', :ci_guard, type: :request do
  let(:operator) { create(:beuser) }

  def log_in
    post admin_log_in_path, params: { email: operator.email, password: operator.password }
    expect(response).to redirect_to(admin_dashboard_path)
  end

  def page
    Nokogiri::HTML(response.body)
  end

  def row(user)
    page.at_css("tr[data-id='#{user.id}']")
  end

  def cell(user, column)
    row(user).at_css("td[data-column='#{column}']").text.strip
  end

  it 'asks for the sign-in of the backend' do
    get deleted_admin_users_path
    expect(response).to redirect_to(admin_log_in_path)
  end

  it 'lists the deleted accounts alone, with who deleted them, how and why' do
    living = create(:user)
    removed = create(:user, deleted_at: 1.hour.ago, active: false)
    unrecorded = create(:user, deleted_at: 40.days.ago, active: false)
    create(:user_deletion, deleted_user_id: removed.id, deleter: operator, source: 'backend', reason: 'Asked for it', deleted_at: 1.hour.ago)
    log_in

    get deleted_admin_users_path

    expect(response).to have_http_status(:ok)
    expect(row(living)).to be_nil
    expect(cell(removed, :deleter)).to eq(operator.email)
    expect(cell(removed, :source)).to eq(I18n.t('admin.deleted_users.sources.backend'))
    expect(cell(removed, :reason)).to eq('Asked for it')
    # From before the deletions were recorded: named as unknown, not left empty.
    expect(cell(unrecorded, :deleter)).to eq(I18n.t('views.common.unknown'))
    expect(cell(unrecorded, :reason)).to eq(I18n.t('admin.deleted_users.no_reason'))
    expect(cell(unrecorded, :deleted)).to eq(I18n.l(unrecorded.deleted_at.to_date))
    # Nothing is left to open.
    expect(page.css('tbody a')).to be_empty
    expect(response.body).not_to match(/translation[ _]missing/i)
  end

  it 'says so when nobody was deleted' do
    log_in

    # The admin area sets no language of its own: it answers in the one of the process.
    I18n.with_locale(:en) { get deleted_admin_users_path }

    expect(page.at_css('#dir-empty').text.strip).to eq(I18n.t('admin.deleted_users.empty', locale: :en))
    expect(response.body).not_to match(/translation[ _]missing/i)
  end
end
