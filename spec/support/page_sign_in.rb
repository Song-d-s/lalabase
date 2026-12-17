# frozen_string_literal: true

# A test sign-in goes to the page an example opens.
#
# `sign_in` of a browser spec leaves the user with Warden, and the next request that
# reaches the server takes it, whoever sends it (Warden::Test::Helpers#login_as). An
# open page sends requests by itself: the live load and the read of a conversation, the
# session check, the cable. With two browsers in one example the page of the first one
# could take the sign-in made for the second: the second visit ended at the sign-in
# page, and the first browser was somebody else from then on. Five files worked around it
# by signing both people in "on quiet pages first", and a run of the guard list with slow
# answers still had four examples red that way on 2026-12-17.
#
# So a request a page sends by itself never takes it. The browser says which those are:
# a page somebody opens is fetched with `Sec-Fetch-Mode: navigate`, a script's request, a
# picture and a socket with another mode. A request without the header (request specs, the
# rack_test driver) takes the sign-in as before.
#
# ⚠️ So a sign-in in front of something else than `visit` (a click Turbo fetches) waits
# for the next page that is opened.
#
# `asset_request?` is the one question Warden asks before it hands a waiting sign-in or
# sign-out over (Warden.test_mode!), and nothing else calls it.
# Guard: spec/system/browser_sign_in_spec.rb.
module PageSignIn
  OPENS_A_PAGE = 'navigate'

  def asset_request?
    super || sent_by_an_open_page?
  end

  private

  def sent_by_an_open_page?
    mode = env['HTTP_SEC_FETCH_MODE']
    mode.present? && mode != OPENS_A_PAGE
  end
end

Warden::Proxy.prepend(PageSignIn)
