# frozen_string_literal: true

require 'rails_helper'

# Guard: the words of the admin menu and of its start page exist in both languages.
#
# Read from the files as they are loaded, not through I18n.t: with the fallback to German a
# text that is missing in English answers in German, and nothing looks wrong.
RSpec.describe 'Admin menu and dashboard texts' do
  def keys(locale, *path)
    I18n.backend.send(:init_translations) unless I18n.backend.initialized?
    (I18n.backend.send(:translations)[locale].dig(*path) || {}).compact_blank.keys
  end

  [%i[views admin navigation], %i[admin dashboard]].each do |path|
    it "has #{path.join('.')} in German and in English" do
      german = keys(:de, *path)

      expect(german).not_to be_empty
      expect(keys(:en, *path)).to match_array(german)
    end
  end

  # The menu builds its keys from the name of an entry, so no search finds them.
  it 'has a text for every entry the menu draws' do
    template = Rails.root.join('app/views/admin/common/_navigation.html.erb').read
    entries = template.scan(/admin_navigation_item :(\w+)/).flatten.map(&:to_sym)

    expect(entries.size).to be > 10
    expect(entries - keys(:de, :views, :admin, :navigation)).to be_empty
  end
end
