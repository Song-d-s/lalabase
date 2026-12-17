# frozen_string_literal: true

require 'rails_helper'

# What:  A browser click waits while a CSS transition moves the page or a page visit of
#        Turbo runs, and clicks once that has ended (ClickWhenStill in
#        spec/support/capybara.rb).
# Type:  System spec, with both Selenium drivers of the suite.
# Why:   The driver measures where an element is, then presses and releases the
#        mouse there a moment later. A lane that slides open or shut moves the
#        rows between those steps. On 2026-12-04 a row clicked right after the
#        lane's ✕ got the press and the release on two different rows, the click
#        went to an ancestor of both, and the lane stayed shut: red in the guards
#        job, green on every local run.
#
#        A page visit takes the whole page away in the same moment: on 2026-12-17 a
#        row of a list that was just asking for itself again was clicked for nothing.
#
# Whether such a click hits is chance, so these examples do not click into
# motion and hope. They ask WHEN the click arrived, measured by the page's own
# clock, which comes out the same on every machine. Without the wait the click
# arrives while the block above the button is still shrinking.
RSpec.describe 'A click while the page slides', type: :system do
  # A white layer over the sign-in page: a block that eases one property for
  # `slide_ms` (the slide), and below it a button and a checkbox. The page notes
  # when the slide started and ended and when each click arrived.
  def start_slide(slide_ms:, property: 'height')
    page.execute_script(<<~JS, slide_ms, property)
      const [slideMs, property] = arguments;
      document.body.insertAdjacentHTML("beforeend", `
        <div id="click-probe" style="position: fixed; inset: 0; z-index: 2147483647; background-color: #fff;">
          <div id="click-probe-slide" style="height: 200px; background-color: #fff;"></div>
          <button type="button" id="click-probe-button" style="display: block; width: 240px; height: 40px;">Probe</button>
          <input type="checkbox" id="click-probe-box" style="width: 24px; height: 24px;">
        </div>`);
      const probe = window.clickProbe = { clicks: [], started: null, ended: null };
      const slide = document.getElementById("click-probe-slide");
      for (const id of ["click-probe-button", "click-probe-box"]) {
        document.getElementById(id).addEventListener("click", () => probe.clicks.push(performance.now()));
      }
      slide.addEventListener("transitionend", () => { probe.ended = performance.now(); });
      slide.getBoundingClientRect();
      slide.style.transition = `${property} ${slideMs}ms linear`;
      if (property === "height") slide.style.height = "0px";
      else slide.style.backgroundColor = "#000";
      probe.started = performance.now();
    JS
  end

  def probe = page.evaluate_script('window.clickProbe')

  # A real visit of the page it stands on, whose answer the server keeps until `seconds`
  # have passed. The page notes when the visit started and when the new page stood.
  def start_visit(seconds:)
    allow_any_instance_of(Users::SessionsController).to receive(:new).and_wrap_original do |original|
      sleep seconds
      original.call
    end
    page.execute_script(<<~JS, new_user_session_path(visit: 'probe'))
      const probe = window.clickProbe = { clicks: [], started: performance.now(), ended: null };
      document.addEventListener("click", () => probe.clicks.push(performance.now()), true);
      document.addEventListener("turbo:load", () => { probe.ended = performance.now(); }, { once: true });
      Turbo.visit(arguments[0]);
    JS
  end

  %i[selenium_chrome_headless selenium_chrome_headless_full].each do |driver|
    context "with #{driver}" do
      before do
        driven_by driver
        visit new_user_session_path
      end

      it 'clicks the button once the block above it has stopped shrinking' do
        start_slide(slide_ms: 600)
        find_by_id('click-probe-button').click

        expect(probe['clicks'].size).to eq(1)
        expect(probe['ended']).not_to be_nil
        expect(probe['clicks'].first).to be >= probe['ended']
      end

      it 'checks a box once the block above it has stopped shrinking' do
        start_slide(slide_ms: 600)
        check 'click-probe-box'

        expect(find_by_id('click-probe-box')).to be_checked
        expect(probe['ended']).not_to be_nil
        expect(probe['clicks'].first).to be >= probe['ended']
      end

      it 'clicks on the page a running visit brings, not on the one it takes away' do
        start_visit(seconds: 0.6)
        find_field('user[email]').click

        expect(probe['clicks'].size).to eq(1)
        expect(probe['ended']).not_to be_nil
        expect(probe['clicks'].first).to be >= probe['ended']
        expect(page).to have_current_path(new_user_session_path(visit: 'probe'))
      end

      it 'clicks after MAX_VISIT_MS when the visit takes longer' do
        stub_const('ClickWhenStill::MAX_VISIT_MS', 300)
        start_visit(seconds: 2)
        find_field('user[email]').click

        expect(probe['clicks'].size).to eq(1)
        expect(probe['clicks'].first - probe['started']).to be >= 300
        expect(probe['ended']).to be_nil
        expect(page).to have_current_path(new_user_session_path(visit: 'probe'))
      end

      # Turbo cancels a visit without clearing aria-busy on <html> (Visit#cancel): the
      # attribute stays until the next visit completes, and every click would wait.
      it 'does not wait for a visit that was cancelled' do
        start_visit(seconds: 2)
        cancelled = page.evaluate_script(<<~JS)
          (() => { Turbo.navigator.currentVisit.cancel(); return performance.now(); })()
        JS
        expect(page.evaluate_script('document.documentElement.getAttribute("aria-busy")')).to eq('true')
        find_field('user[email]').click

        expect(probe['clicks'].size).to eq(1)
        expect(probe['clicks'].first - cancelled).to be < ClickWhenStill::MAX_WAIT_MS
      end

      it 'does not wait for a transition that only repaints' do
        start_slide(slide_ms: 3000, property: 'background-color')
        find_by_id('click-probe-button').click

        expect(probe['clicks'].size).to eq(1)
        expect(probe['clicks'].first - probe['started']).to be < ClickWhenStill::MAX_WAIT_MS / 2
      end

      it 'clicks after MAX_WAIT_MS when the slide runs longer' do
        start_slide(slide_ms: 5000)
        find_by_id('click-probe-button').click

        expect(probe['clicks'].size).to eq(1)
        expect(probe['clicks'].first - probe['started']).to be >= ClickWhenStill::MAX_WAIT_MS
        expect(probe['ended']).to be_nil
      end
    end
  end

  # Capybara lets an async script run for default_max_wait_time. A wait longer than that
  # is stopped by the browser: the click then goes without waiting for anything, and
  # wait_until_at_rest fails with a script timeout.
  it 'ends both waits before the browser stops the script' do
    expect(ClickWhenStill::MAX_VISIT_MS + ClickWhenStill::MAX_WAIT_MS).to be < Capybara.default_max_wait_time * 1000
  end
end
