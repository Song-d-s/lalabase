# frozen_string_literal: true

require 'rails_helper'

# What:  An element that went stale is found again by the rule it was found by
#        (FoundAgainAsFound in spec/support/capybara.rb).
# Type:  System spec with a real Chrome: the page is replaced between the moment
#        an element is found and the moment it is clicked.
# Why:   Capybara 3.40.0 finds `click_on 'ändern'` by the exact text first. When
#        the page was replaced before the click, it looked for the element again by
#        part of a text and took the first hit: the button beside it, whose title
#        ends in the same word. The click arrived there and the driver reported
#        success (filter_bar_chips_spec.rb, 2026-12-17).
RSpec.describe 'An element that is found again', type: :system do
  before { visit new_user_session_path }

  # Two buttons, the first of which carries the text of the second in its title. Drawn
  # again, they are new elements of the same words, as after a page visit.
  def draw_buttons(*words)
    page.execute_script(<<~JS, words)
      document.body.innerHTML = arguments[0].map((word) =>
        `<button type="button" title="${word === "ändern" ? "" : "Etikett ändern"}">${word}</button>`).join("");
      window.clicked = [];
      document.querySelectorAll("button").forEach((button) =>
        button.addEventListener("click", () => window.clicked.push(button.textContent)));
    JS
  end

  it 'is the one that was found by its exact text, not a neighbour that contains it' do
    draw_buttons('Etikett', 'ändern')
    word = find_button('ändern')
    draw_buttons('Etikett', 'ändern')

    word.click

    expect(page.evaluate_script('window.clicked')).to eq(['ändern'])
  end

  it 'is still found by part of a text when that is how it was found' do
    draw_buttons('Etikett')
    label = find_button('Etik')
    draw_buttons('Etikett')

    label.click

    expect(page.evaluate_script('window.clicked')).to eq(['Etikett'])
  end

  # The neighbour stands there, the element itself does not any more.
  it 'is no neighbour when it did not come back' do
    draw_buttons('Etikett', 'ändern')
    word = find_button('ändern')
    draw_buttons('Etikett')

    Capybara.using_wait_time(0.5) do
      expect { word.click }.to raise_error(Selenium::WebDriver::Error::StaleElementReferenceError)
    end
    expect(page.evaluate_script('window.clicked')).to eq([])
  end
end
