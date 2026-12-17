# frozen_string_literal: true

require 'rails_helper'

# What:  The test sign-in of a browser spec is taken by the page the example opens,
#        never by a request another open page sends by itself (PageSignIn in
#        spec/support/page_sign_in.rb).
# Type:  System spec with two browsers.
# Why:   Warden hands a waiting sign-in to the next request. An open conversation asks for
#        new messages, checks its session and books reads by itself, so its browser took
#        the sign-in made for the other one, whose visit then ended at the sign-in page:
#        red in the guard list on a slow run, green on every other one.
#
# Whether a background request comes first is chance, so the example sends one on purpose
# and waits for its answer before it opens the page.
RSpec.describe 'The sign-in of a browser spec', type: :system do
  before { Prosopite.pause }
  after { Prosopite.resume }

  let(:user) { create(:user) }

  # What the page in this browser is answered when its script asks who is signed in.
  def status_asked_by_the_page
    page.evaluate_async_script(<<~JS, session_touch_path(check: 1))
      const [url, done] = arguments;
      fetch(url, { headers: { Accept: "application/json" }, redirect: "manual" }).then((response) => done(response.status));
    JS
  end

  it 'waits for the page that is opened, whatever an open page asks before' do
    visit new_user_session_path
    sign_in user

    expect(status_asked_by_the_page).to eq(401)

    Capybara.using_session(:other) do
      visit edit_user_preferences_path
      expect(page).to have_current_path(edit_user_preferences_path)
      expect(status_asked_by_the_page).to eq(200)
    end
    expect(status_asked_by_the_page).to eq(401)
  end
end
