# frozen_string_literal: true

require 'rails_helper'

# What: the page title (h1) stands at the same place on every list page:
#       the same distance from the left edge and from the top of the main
#       column as on "Alle Meetings". The list below starts at the same left
#       edge as the title.
# Why:  until 2026-11-10 the pages built on the people head (Personen, Inbox,
#       Glossar) indented head, tools and list by another 24 px and the head
#       by 20 px from the top, on top of the main column's own padding: their
#       title stood 24 px further right and 20 px lower than everywhere else.
#       Measured in a browser, because the offset is a sum of paddings in
#       several places that no single file shows.
RSpec.describe 'Page title edge', type: :system do
  include AllPeopleHelpers

  before { Prosopite.pause }
  after  { Prosopite.resume }

  let(:organisation) { create(:organisation) }
  let(:user) { create(:user) }
  let(:role) { create(:admin_role, organisation: organisation) }
  # Without an accessible project the reference page redirects to the dashboard.
  let!(:project) { ActsAsTenant.with_tenant(organisation) { create(:project, organisation: organisation) } }

  before do
    ActsAsTenant.with_tenant(organisation) do
      create(:membership, user: user, organisation: organisation, role: role, active: true)
      create(:person, organisation: organisation)
    end
    login_as(user, scope: :user)
    page.driver.browser.manage.window.resize_to(1400, 800)
  end

  # Title and first list edge relative to <main>, in whole pixels.
  def edges(path, list_selector)
    visit path
    expect_landed_on(path)
    expect(page).to have_css('main h1')
    page.evaluate_script(<<~JS)
      (function () {
        var content = document.querySelector('main');
        var main = content.getBoundingClientRect();
        var title = document.querySelector('main h1').getBoundingClientRect();
        var list = document.querySelector(#{list_selector.to_json});
        return { surface: getComputedStyle(content).backgroundColor, fills_window: main.bottom >= innerHeight,
                 title_left: Math.round(title.left - main.left),
                 title_top: Math.round(title.top - main.top),
                 list_left: list && Math.round(list.getBoundingClientRect().left - main.left) };
      })()
    JS
  end

  # A redirect must not keep a measurement green: the title stands at the same place
  # on the page a redirect lands on. So the visit has to have landed on the page it
  # names, by its address and by the name the page gives itself: the crumb's page
  # below a section, the open tab on a tab page. And it stands: <main> eases into its
  # margin and its background while the page is being read in.
  def expect_landed_on(path, crumb_page: nil, open_tab: nil)
    expect(page).to have_current_path(path)
    expect(page).to have_css('main [data-section-crumb] [aria-current="page"]', exact_text: crumb_page) if crumb_page
    expect(page).to have_css('main nav:not([data-section-crumb]) [aria-current="page"]', exact_text: open_tab) if open_tab
    wait_until_at_rest
  end

  it 'puts the title of Personen, Mitteilungen and Glossar where "Alle Meetings" puts it' do
    reference = edges(organisation_meetings_path(organisation), 'main h1')

    {
      'Personen' => [organisation_people_path(organisation), '.people-tools > :first-child'],
      'Mitteilungen' => [organisation_notifications_path(organisation, state_filters: %w[read unread]), '.people-list'],
      'Glossar' => [organisation_glossary_terms_path(organisation), '.people-tools > :first-child']
    }.each do |name, (path, list_selector)|
      measured = edges(path, list_selector)

      expect([measured['title_left'], measured['title_top']])
        .to eq([reference['title_left'], reference['title_top']]), "title of #{name}: #{measured.inspect}"
      expect(measured['list_left']).to eq(measured['title_left']), "#{list_selector} of #{name}: #{measured.inspect}"
    end
  end

  it 'aligns the account list and the app seat roster with the account title', :app_seats do
    account = create(:account, owner: user)
    paid_member(create(:organisation, account: account))
    book_seats(account, seats: 2)
    create(:organisation, account: create(:account, owner: user))
    reference = edges(organisation_meetings_path(organisation), 'main h1')

    {
      billing_accounts_path => '[data-billing-list] .list-table',
      billing_account_app_seats_path(account) => '#app_seats_roster .list-table'
    }.each do |path, selector|
      measured = edges(path, selector)
      expect_landed_on(path)
      expect(measured.slice('title_left', 'title_top')).to eq(reference.slice('title_left', 'title_top'))
      expect(measured['list_left']).to eq(measured['title_left'])
      expect(find("#{selector} thead tr").rect.height).to eq(56)
      expect(first("#{selector} tbody tr").rect.height).to eq(56)
    end
  end

  it 'fills the available width with the tag table under its list header' do
    ActsAsTenant.with_tenant(organisation) { create(:tag, organisation: organisation) }
    measured = edges(organisation_tags_path(organisation), '[data-tag-list]')
    expect(measured['list_left']).to eq(measured['title_left'])
    table = find('[data-tag-list]')
    header = find('main .list-tab-bar')
    expect(table.rect.width).to eq(header.rect.width)
    expect(table.rect.y - header.rect.y - header.rect.height).to eq(14)
  end

  it 'aligns the billings table with the page title below the filters and summary' do
    ActsAsTenant.with_tenant(organisation) { create(:time_session_group, organisation: organisation, creator: user) }
    measured = edges(organisation_time_session_groups_path(organisation), '.billing-table')
    expect(measured['list_left']).to eq(measured['title_left'])
    expect(tab_offsets_from_sidebar['divider']).to eq(0)
    expect(find('.billing-table thead tr').rect.height).to eq(56)
    expect(find('.billing-table tbody tr').rect.height).to eq(56)
  end

  # The filter bar can have more rows below the tabs. Compare the divider
  # of the tab row itself with the one below the organisation switcher.
  def tab_offsets_from_sidebar
    sidebar = find('#sidebar [data-sidebar-header]')
    tab = first('main [role="tablist"] [role="tab"], main nav [data-controller="tab-strip"] a, main [data-all-people-count]', minimum: 1)
    page.evaluate_script(<<~JS, sidebar, tab)
      ((sidebar, tab) => {
        const row = tab.closest('.list-tab-bar, [data-fb-tabrow], nav');
        const divider = el => {
          const width = parseFloat(getComputedStyle(el).borderBottomWidth);
          if (!width) throw new Error('Missing divider on ' + el.className);
          return el.getBoundingClientRect().bottom - width;
        };
        const label = el => {
          const words = document.createTreeWalker(el, NodeFilter.SHOW_TEXT, {
            acceptNode: node => node.textContent.trim() ? NodeFilter.FILTER_ACCEPT : NodeFilter.FILTER_SKIP
          });
          const text = document.createRange();
          text.selectNodeContents(words.nextNode());
          return text.getBoundingClientRect().top;
        };
        return { divider: divider(row) - divider(sidebar), label: label(tab) - label(sidebar.querySelector('summary')) };
      })(arguments[0], arguments[1])
    JS
  end

  it 'aligns the tab labels and dividers with the organisation switcher in the sidebar' do
    join_organisation(user, create(:organisation), admin: true)
    # A participant suggestion must leave the tabs in place, too.
    ActsAsTenant.with_tenant(organisation) do
      meeting = create(:meeting, project: project, organisation: organisation)
      create(:meeting_participant, meeting: meeting, display_name: user.display_name)
    end
    meetings = organisation_meetings_path(organisation)
    project_meetings = organisation_project_meetings_path(organisation, project)
    paths = [
      all_inboxes_path,
      all_conversations_path,
      all_people_path,
      organisation_conversations_path(organisation),
      organisation_notifications_path(organisation, state_filters: %w[read unread]),
      organisation_projects_path(organisation),
      organisation_time_sessions_path(organisation),
      meetings,
      project_meetings,
      organisation_people_path(organisation),
      organisation_glossary_terms_path(organisation),
      organisation_memberships_path(organisation)
    ]
    paths.each do |path|
      visit path
      expect_landed_on(path)
      expect(page).to have_css('main h2', text: I18n.t('views.organisations.meetings.claim.heading')) if [meetings, project_meetings].include?(path)
      offsets = tab_offsets_from_sidebar
      expect(offsets).to eq('divider' => 0, 'label' => 0), "Offsets from sidebar at #{path}: #{offsets.inspect}"
    end
  end

  # The page surface used to match the sidebar until a member was opened.
  it 'gives management the title position and full-height surface of "Alle Meetings"' do
    organisation.update!(data_import_enabled: true)
    reference = edges(organisation_meetings_path(organisation), 'main h1')
    expect(reference['fills_window']).to be(true)
    expect(reference['surface']).not_to eq(find('#sidebar').evaluate_script('getComputedStyle(this).backgroundColor'))

    {
      'Allgemein' => organisation_settings_path(organisation),
      'Mitglieder' => organisation_memberships_path(organisation),
      'Zugriffsübersicht' => organisation_access_matrix_index_path(organisation),
      'Rollen und Rechte' => organisation_roles_path(organisation),
      'Rechte-Matrix' => organisation_roles_path(organisation, view: 'matrix'),
      'Tags' => organisation_tags_path(organisation),
      'Darstellung' => organisation_appearance_path(organisation),
      'Import' => organisation_codebase_import_files_path(organisation)
    }.each do |name, path|
      measured = edges(path, 'main h1')

      expect(page).to have_css('#sidebar [data-management-nav]')
      expect(measured).to eq(reference), name
    end
  end

  # "Mein Konto" kept the tone of the sidebar when the management area got the content
  # tone: only the billing accounts, a list, stood apart from it (until 2026-12-17).
  it 'gives the pages of "Mein Konto" the title position and full-height surface of "Alle Meetings"' do
    token = create(:personal_access_token, user: user, organisations: [organisation])
    # Two billing accounts: with one, the list leads straight to it.
    create_list(:account, 2, owner: user).each { |account| create(:organisation, account: account) }
    reference = edges(organisation_meetings_path(organisation), 'main h1')

    {
      'Account' => edit_user_registration_path,
      'Passwort' => edit_user_registration_password_path,
      'Account löschen' => new_account_deletion_path,
      'Rechnungskonten' => billing_accounts_path,
      'Datenexport' => user_data_export_path,
      'API-Tokens' => users_personal_access_tokens_path,
      'Neuer Token' => new_users_personal_access_token_path,
      'Token umbenennen' => edit_users_personal_access_token_path(token),
      'Präferenzen' => edit_user_preferences_path
    }.each do |name, path|
      measured = edges(path, 'main h1')

      expect(page).to have_css('#sidebar [data-account-sidebar]')
      expect(measured).to eq(reference), "#{name}: #{measured.inspect}"
    end
  end

  # A page with neither a list nor a lane stood on the tone of the sidebar until
  # 2026-12-17. The title of these pages is their own business, the surface is not.
  it 'gives every other page the full-height surface of "Alle Meetings"' do
    join_organisation(user, create(:organisation), admin: true)
    tone = lambda do |path|
      visit path
      expect(page).to have_css('main.page-surface')
      find('main.page-surface').evaluate_script(
        '[getComputedStyle(this).backgroundColor, this.getBoundingClientRect().bottom >= innerHeight]'
      )
    end
    surface = tone.call(organisation_meetings_path(organisation))

    {
      'Organisationsauswahl' => select_organisation_path,
      'Neue Organisation' => new_organisation_path,
      'Übersicht' => organisation_root_path(organisation_id: organisation.id),
      'Suche' => organisation_power_search_path(organisation),
      'Neue Nachricht' => new_organisation_conversation_path(organisation),
      'Projekt-Dashboard' => organisation_project_path(organisation, project),
      'Projekteinstellungen' => edit_organisation_project_path(organisation, project),
      'Hilfe' => help_path
    }.each do |name, path|
      expect(tone.call(path)).to eq(surface), name
    end
    expect(surface).to eq([surface.first, true])
    expect(surface.first).not_to eq(find('#sidebar').evaluate_script('getComputedStyle(this).backgroundColor'))
  end

  # A file uploaded to the organisation's import by the user.
  def import_file(*traits, **attributes)
    ActsAsTenant.with_tenant(organisation) do
      create(:codebase_import_file, *traits, organisation: organisation, user: user, **attributes)
    end
  end

  it 'keeps the roles title and list in place when opening a new or existing role directly' do
    team = ActsAsTenant.with_tenant(organisation) { create(:role, organisation: organisation, title: 'Team') }
    reference = edges(organisation_meetings_path(organisation), 'main h1')
    expect(edges(organisation_roles_path(organisation), '#list-view table')).to eq(reference)
    list_top = find('#list-view table').rect.y

    {
      new_organisation_role_path(organisation) => I18n.t('organisations.roles.new.title'),
      edit_organisation_role_path(organisation, team) => team.title
    }.each do |path, heading|
      expect(edges(path, '#list-view table')).to eq(reference)
      expect(page).to have_css('#sidebar [data-management-nav]')
      expect(page).to have_css('.role-panel h2', exact_text: heading)
      expect(page).to have_no_css('main [data-section-crumb]')
      expect(find('#list-view table').rect.y).to eq(list_top)
    end
  end

  # A page below a section keeps the section's head and adds the crumb line
  # under it: its title stands where the section's stands, and the crumb starts
  # on the title's left edge. Measured at the crumb's link, the first thing the
  # line shows: a padding inside the line moves the text, not the line's box.
  # The invitation form, the two forms of a tag and the eight pages of the
  # import, each with the file it needs
  # (spec/requests/organisations/management_pages_below_spec.rb), and with the name
  # its crumb gives it: an import preview of an unfit file lands on the file's page,
  # which has a crumb at the same place.
  it 'puts the title of the pages below a section where "Alle Meetings" puts it, and their crumb on its left edge' do
    organisation.update!(data_import_enabled: true)
    tag = ActsAsTenant.with_tenant(organisation) { create(:tag, organisation: organisation, name: 'kunde-a') }
    ActsAsTenant.with_tenant(organisation) { create(:tag, organisation: organisation, name: 'kunde a') }
    tickets = import_file(:with_valid_tickets_xml, original_filename: 'beispiel_tickets.xml')
    users = import_file(:with_valid_users_xml, original_filename: 'beispiel_users.xml')
    times = import_file(:with_valid_time_tracking_xml, original_filename: 'beispiel_zeiten.xml')
    processed_in_project = import_file(:with_valid_tickets_xml, :processed, original_filename: 'beispiel_tickets.xml', project: project)
    processed = import_file(:with_valid_tickets_xml, :processed, original_filename: 'beispiel_tickets.xml')
    ActsAsTenant.with_tenant(organisation) do
      create(:ticket, project: project, organisation: organisation)
      create(:imported_object, organisation: organisation, metadata: { 'import_file_id' => processed.id })
    end
    reference = edges(organisation_meetings_path(organisation), 'main h1')
    import_title = ->(key) { I18n.t("views.organisations.codebase_import_files.#{key}") }

    {
      'Mitglied einladen' => [new_organisation_invitation_path(organisation), I18n.t('organisations.invitations.new.title')],
      'Tag umbenennen' => [edit_organisation_tag_path(organisation, tag), I18n.t('views.organisations.tags.edit.title', name: 'kunde-a')],
      'Tag zusammenführen' => [new_merge_organisation_tag_path(organisation, tag),
                               I18n.t('views.organisations.tags.new_merge.title', name: 'kunde-a')],
      'CodebaseHQ Datei hochladen' => [new_organisation_codebase_import_file_path(organisation), import_title.call('new.title')],
      'Importdatei' => [organisation_codebase_import_file_path(organisation, tickets), 'beispiel_tickets.xml'],
      'User-Import Vorschau' => [preview_import_organisation_codebase_import_file_path(organisation, users), import_title.call('preview_import.title')],
      'Ticket-Import Preview' => [preview_tickets_organisation_codebase_import_file_path(organisation, tickets), import_title.call('preview_tickets.title')],
      'Projekt für Zeit-Einträge-Import auswählen' => [select_project_organisation_codebase_import_file_path(organisation, times),
                                                       import_title.call('select_project.title_time')],
      'Zeit-Einträge Import Preview' => [preview_time_sessions_organisation_codebase_import_file_path(organisation, times, project_id: project.id),
                                         import_title.call('preview_time_sessions.title')],
      'Uploads zuordnen' => [assign_uploads_organisation_codebase_import_file_path(organisation, processed_in_project, project_id: project.id),
                             import_title.call('assign_uploads.title')],
      'Import Rollback bestätigen' => [rollback_organisation_codebase_import_file_path(organisation, processed), import_title.call('rollback.title')]
    }.each do |name, (path, crumb_page)|
      measured = edges(path, 'main [data-section-crumb] a')

      expect_landed_on(path, crumb_page: crumb_page)
      expect(page).to have_css('#sidebar [data-management-nav]')
      expect([measured['title_left'], measured['title_top']])
        .to eq([reference['title_left'], reference['title_top']]), "title of #{name}: #{measured.inspect}"
      expect(measured['list_left']).to eq(measured['title_left']), "crumb of #{name}: #{measured.inspect}"
    end
  end

  # The KI section (S3) has a tab row of its own, and the pages below a tab keep
  # it, the tab marked as their parent, with the crumb under it. The title stands
  # where every section puts its own, on a tab page and on a page below a tab, and
  # the crumb starts on the title's left edge.
  it 'puts the title of KI where "Alle Meetings" puts it, on a tab and below one, and the crumb there on its left edge' do
    reference = edges(organisation_meetings_path(organisation), 'main h1')
    ai_t = ->(key) { I18n.t("views.organisations.ai_overview.#{key}") }

    {
      'KI Übersicht' => [organisation_ai_overview_path(organisation), ai_t.call('pages.overview')],
      'Verbrauch' => [organisation_ai_usage_path(organisation), ai_t.call('usage.title')]
    }.each do |name, (path, tab)|
      measured = edges(path, 'main h1')

      expect_landed_on(path, open_tab: tab)
      expect(page).to have_css('#sidebar [data-management-nav]')
      expect([measured['title_left'], measured['title_top']])
        .to eq([reference['title_left'], reference['title_top']]), "title of #{name}: #{measured.inspect}"
    end

    path = new_organisation_prompt_persona_path(organisation)
    measured = edges(path, 'main [data-section-crumb] a')

    expect_landed_on(path, crumb_page: I18n.t('views.organisations.prompt_personas.new.title'))
    expect(page).to have_css('#sidebar [data-management-nav]')
    expect([measured['title_left'], measured['title_top']])
      .to eq([reference['title_left'], reference['title_top']]), "title of Neue Persona: #{measured.inspect}"
    expect(measured['list_left']).to eq(measured['title_left']), "crumb of Neue Persona: #{measured.inspect}"
  end

  # The distance from the crumb line down to the element under it, in whole pixels.
  def distance_under_crumb
    page.evaluate_script(<<~JS)
      (function () {
        var crumb = document.querySelector('main [data-section-crumb]');
        var next = crumb.nextElementSibling;
        while (next && !next.getClientRects().length) { next = next.nextElementSibling; }
        return next && Math.round(next.getBoundingClientRect().top - crumb.getBoundingClientRect().bottom);
      })()
    JS
  end

  # The content keeps the distance under the crumb that it has under a head
  # without one (organisations/shared/_section_crumb): 24 px under the title
  # box, 14 px under a tab bar.
  it 'keeps the content 24 px under the crumb, and 14 px where a tab bar stands above the crumb' do
    organisation.update!(data_import_enabled: true)
    tag = ActsAsTenant.with_tenant(organisation) { create(:tag, organisation: organisation, name: 'kunde-a') }

    {
      'CodebaseHQ Datei hochladen' => [new_organisation_codebase_import_file_path(organisation), 24],
      'Tag umbenennen' => [edit_organisation_tag_path(organisation, tag), 24],
      'Mitglied einladen' => [new_organisation_invitation_path(organisation), 14]
    }.each do |name, (path, distance)|
      visit path
      expect(page).to have_css('main [data-section-crumb]')
      measured = distance_under_crumb

      expect(measured).to eq(distance), "distance under the crumb of #{name}: #{measured.inspect} px, not #{distance}"
    end
  end

  # Nachrichten stands on a bar of its two views ("Alle", "Archiviert"), as
  # Personen, Glossar and the inbox do: the bar right under the title box, and the
  # bar's divider is the line above the rows. Until 2026-12-04 the head dropped its
  # margin with no bar under it, and the list's ink line sat right under the
  # organisation's name; with the bar the list's own ink line would double the divider.
  it 'puts the bar of Nachrichten right under its title box, and its divider above the rows' do
    join_organisation(user, create(:organisation), admin: true)
    other = create(:user)
    ActsAsTenant.with_tenant(organisation) do
      create(:membership, user: other, organisation: organisation, role: role, active: true)
      result = Actors::StartConversation.call(organisation: organisation, current_user: user,
                                              params: { title: 'Abstimmung', body: 'Hallo', recipient_ids: [other.id] })
      raise result.errors.to_s unless result.success?
    end

    visit organisation_conversations_path(organisation)
    expect(page).to have_css('.conversations-page .list-tab-bar [data-conversation-list-tab]', count: 2)
    expect(page).to have_css('.conversations-page .people-list')
    measured = page.evaluate_script(<<~JS)
      (function () {
        var box = document.querySelector('.conversations-page .people-head > :first-child').getBoundingClientRect();
        var bar = document.querySelector('.conversations-page .list-tab-bar').getBoundingClientRect();
        var list = document.querySelector('.conversations-page .people-list');
        return { bar: Math.round(bar.top - box.bottom), list: Math.round(list.getBoundingClientRect().top - bar.bottom),
                 line: getComputedStyle(list).borderTopWidth };
      })()
    JS

    expect(measured).to eq('bar' => 0, 'list' => 0, 'line' => '0px'), "Nachrichten under its title box: #{measured.inspect}"
    expect_list_ruling('[data-conversation-row]:last-child .people-row')

    visit all_conversations_path
    expect_landed_on(all_conversations_path)
    expect_list_ruling('[data-conversation-row]:last-child .people-row')
  end

  # A file name may have no break point at all, and the crumb shows it twice:
  # as the way back on the pages below a file, as the page on the file's own
  # page. Until 2026-11-11 the way back widened the page on a phone
  # (scrollWidth 508 at 500 px on the ticket preview). The screen is the root's
  # clientWidth, not window.innerWidth: in the phone emulation innerWidth grows
  # with a page that is too wide (509 for 509). The name ends at main's content
  # edge, its right minus its padding: main's own edge would let a name reach
  # into that padding and stay green.
  it 'breaks a long file name in the crumb on a phone instead of widening the page' do
    organisation.update!(data_import_enabled: true)
    file_name = 'codebase_export_beispielprojekt_tickets_vollstaendig_2026_11_11.xml'
    file = import_file(:with_valid_tickets_xml, original_filename: file_name)
    page.driver.browser.execute_cdp('Emulation.setDeviceMetricsOverride', width: 390, height: 844, deviceScaleFactor: 1, mobile: true)

    {
      'the way back on the ticket preview' => [preview_tickets_organisation_codebase_import_file_path(organisation, file), 'a'],
      'the page on the file page' => [organisation_codebase_import_file_path(organisation, file), '[aria-current="page"]']
    }.each do |place, (path, selector)|
      name_selector = "main [data-section-crumb] #{selector}"
      visit path
      expect(page).to have_css(name_selector, text: file_name)
      measured = page.evaluate_script(<<~JS)
        (function () {
          var name = document.querySelector(#{name_selector.to_json}).getBoundingClientRect();
          var main = document.querySelector('main');
          var content_right = main.getBoundingClientRect().right - parseFloat(getComputedStyle(main).paddingRight);
          return { page_width: document.documentElement.scrollWidth, screen_width: document.documentElement.clientWidth,
                   name_right: Math.round(name.right), content_right: Math.round(content_right) };
        })()
      JS

      expect(measured['page_width']).to be <= measured['screen_width'], "#{place}: the page is wider than the phone: #{measured.inspect}"
      expect(measured['name_right']).to be <= measured['content_right'], "#{place}: the name reaches into main's padding: #{measured.inspect}"
    end
  ensure
    page.driver.browser.execute_cdp('Emulation.clearDeviceMetricsOverride')
  end

  # The way back wraps on a phone when it is a long file name (the pages below a
  # file). "‹" before it and "/" after it stand on its first line: until
  # 2026-11-11 both were centred on the whole name and stood between its lines.
  # Measured on the glyphs: the text box of "‹" and of "/" against the box of the
  # name's first line, top and bottom, which share one baseline and one font size.
  it 'keeps "‹" and "/" on the first line of a way back that wraps on a phone' do
    organisation.update!(data_import_enabled: true)
    file = import_file(:with_valid_tickets_xml, original_filename: 'codebase_export_beispielprojekt_tickets_vollstaendig_2026_11_11.xml')
    path = preview_tickets_organisation_codebase_import_file_path(organisation, file)
    page.driver.browser.execute_cdp('Emulation.setDeviceMetricsOverride', width: 390, height: 844, deviceScaleFactor: 1, mobile: true)

    visit path
    expect_landed_on(path, crumb_page: I18n.t('views.organisations.codebase_import_files.preview_tickets.title'))
    measured = page.evaluate_script(<<~JS)
      (function () {
        var crumb = document.querySelector('main [data-section-crumb]');
        var link = crumb.querySelector('a');
        var glyphs = function (node) { var range = document.createRange(); range.selectNodeContents(node); return range.getClientRects(); };
        var name = Array.prototype.find.call(link.childNodes, function (node) { return node.nodeType === 3 && node.textContent.trim(); });
        var lines = glyphs(name);
        var offset = function (element) {
          var box = glyphs(element)[0];
          return [Math.round(box.top - lines[0].top), Math.round(box.bottom - lines[0].bottom)];
        };
        return { lines: lines.length, chevron: offset(link.querySelector('[aria-hidden="true"]')),
                 slash: offset(crumb.querySelector('li > [aria-hidden="true"]')) };
      })()
    JS

    expect(measured['lines']).to be > 1, "the way back does not wrap, so nothing is measured: #{measured.inspect}"
    expect(measured['chevron']).to eq([0, 0]), "‹ against the first line of the name, [top, bottom] in px: #{measured.inspect}"
    expect(measured['slash']).to eq([0, 0]), "/ against the first line of the name, [top, bottom] in px: #{measured.inspect}"
  ensure
    page.driver.browser.execute_cdp('Emulation.clearDeviceMetricsOverride')
  end

  it 'gives global titles the same top inset on phones, without reserving a subtitle' do
    join_organisation(user, create(:organisation), admin: true)
    page.driver.browser.execute_cdp('Emulation.setDeviceMetricsOverride', width: 390, height: 844, deviceScaleFactor: 1, mobile: true)
    [all_inboxes_path, all_conversations_path, all_people_path].each do |path|
      visit path
      expect_landed_on(path)
      title = find('main h1')
      bar = find('main .list-tab-bar')
      expect(page.evaluate_script('arguments[0].getBoundingClientRect().top', title)).to eq(16), path
      expect(page.evaluate_script('arguments[0].getBoundingClientRect().top', bar)).to eq(48), path
    end
  ensure
    page.driver.browser.execute_cdp('Emulation.clearDeviceMetricsOverride')
  end

  # The guide lines are the row divider at half opacity (--list-guide-color).
  def guide_colour(divider) = "rgba(#{divider[/rgb\((.*)\)/, 1]}, 0.5)"

  # Compare the decoration with the last real row, including when a message
  # wraps or the members list ends with pending invitations.
  def expect_list_ruling(last_row = 'main .list-table tbody tr:last-child, main .people-columns + ul > li:last-child')
    ruling = find('main .list-ruling[aria-hidden="true"]')
    measured = page.evaluate_script(<<~JS, find(last_row), ruling)
      ((row, ruling) => {
        const last = row.getBoundingClientRect();
        const box = ruling.getBoundingClientRect();
        const style = getComputedStyle(ruling);
        const pager = document.querySelector('main .pagination-container-compact, main .all-people-paging');
        const column = ruling.closest('.column.list') || document.documentElement;
        return {
          edges: [box.top - last.bottom, box.left - last.left, box.right - last.right],
          height: box.height, size: style.backgroundSize, lines: style.backgroundImage,
          divider: getComputedStyle(row.querySelector('td') || row).borderBottomColor,
          gap: (pager ? pager.getBoundingClientRect().top : innerHeight) - box.bottom,
          scroll: column.scrollHeight - column.clientHeight
        };
      })(arguments[0], arguments[1])
    JS
    expect(measured).to include('edges' => [0, 0, 0], 'size' => '100% 56px', 'scroll' => 0), page.current_path
    expect(measured['height']).to be >= 56
    expect(measured['gap']).to be_between(0, 55)
    expect(measured['lines']).to include("#{guide_colour(measured['divider'])} 1px")
  end

  it 'fills the space below role, tag and archived project tables with the same ruling' do
    ActsAsTenant.with_tenant(organisation) do
      create(:tag, organisation: organisation)
      project.archive!(user)
    end
    [organisation_roles_path(organisation), organisation_tags_path(organisation), organisation_projects_path(organisation, show: 'archived')].each do |path|
      visit path
      expect_landed_on(path)
      expect(find('main .list-table thead tr').rect.height).to eq(56)
      expect(first('main .list-table tbody tr', minimum: 1).rect.height).to eq(56)
      expect_list_ruling
    end
  end

  # A long description takes the spare width of the table, never the letters of the name.
  # A long name of several words wraps between them and keeps the table inside its column.
  it 'keeps a role name on one line beside a long description' do
    role = ActsAsTenant.with_tenant(organisation) do
      create(:role, organisation: organisation, title: 'Externe Projektleitung für Kundenprojekte der Region Süd und Partneragenturen')
      create(:role, organisation: organisation, title: 'Projektleitung', description: 'Verwaltet Projekte und Teams. ' * 30)
    end
    page.current_window.resize_to(1100, 800)
    visit organisation_roles_path(organisation)
    expect_landed_on(organisation_roles_path(organisation))

    name = find('#list-view tbody td:first-child div', exact_text: role.title)
    expect(name.rect.height).to be < 2 * name.evaluate_script('parseFloat(getComputedStyle(this).lineHeight)')
    expect(find('#list-view').evaluate_script('this.scrollWidth - this.clientWidth')).to eq(0)
  end

  it 'keeps invitations above the ruling when the membership lane opens and the window resizes' do
    ActsAsTenant.with_tenant(organisation) { create(:invitation, organisation: organisation, inviter: user, sent_at: Time.current) }
    visit organisation_memberships_path(organisation)
    expect_list_ruling('.members-invitation-row:last-child')
    find('.members-row [data-member-link]').click
    expect(page).to have_css('.members-lane')
    page.current_window.resize_to(1200, 940)
    expect_list_ruling('.members-invitation-row:last-child')
  end

  it 'gives the space back to long lists and to the empty state when filtering people' do
    ActsAsTenant.with_tenant(organisation) do
      create_list(:person, 10, organisation: organisation)
      create(:person, organisation: organisation, name: 'Berta Muster')
    end
    visit organisation_people_path(organisation)
    expect(find('main .list-ruling', visible: :all).rect.height).to eq(0)
    find('.people-tools button[data-fb-search-open-button]').click
    find('#people-search').send_keys('Berta')
    expect(page).to have_css('[data-people-row]', count: 1)
    expect_list_ruling
    find('#people-search').send_keys('xyz')
    expect(page).to have_css('.people-empty')
    expect(page).to have_no_css('main .list-ruling', visible: :all)
  end

  # Measure the rendered words as well as their cells. The people directory
  # has linked list rows and all the other lists have table cells.
  def list_geometry
    page.evaluate_script(<<~JS)
      (() => {
        const tabs = document.querySelector('main .list-tab-bar, main [data-fb-tabrow], .members-page .page-tabs');
        const head = document.querySelector('main .people-columns, main .list-table thead tr');
        const row = document.querySelector('main .people-columns + .people-list > .people-row, main .list-table tbody tr:not([data-ruled-line])');
        const guide = document.querySelector('main .list-table [data-ruled-line] td');
        const label = head.querySelector('.people-columns__link, [data-projects-sort], th.title-header, .all-people-table th:nth-child(2), .members-col-name a');
        const word = document.createTreeWalker(label, NodeFilter.SHOW_TEXT, {
          acceptNode: node => node.textContent.trim() ? NodeFilter.FILTER_ACCEPT : NodeFilter.FILTER_SKIP
        }).nextNode();
        const range = document.createRange();
        range.selectNodeContents(word);
        const style = getComputedStyle(word.parentElement);
        const rect = el => el.getBoundingClientRect();
        const line = el => getComputedStyle(el.querySelector('th, td') || el).borderBottom;
        return {
          gap: rect(head).top - rect(tabs).bottom,
          heights: [rect(head).height, rect(row).height],
          above: Math.round(rect(range).top - rect(head).top),
          below: Math.round(rect(head).bottom - rect(range).bottom),
          type: [style.fontFamily, style.fontSize, style.fontWeight, style.textTransform, style.letterSpacing],
          header: line(head), divider: line(row),
          guide: guide && [line(guide), rect(guide).height, Math.round(rect(guide).width - rect(head).width)]
        };
      })()
    JS
  end

  it 'keeps column labels, row heights and rules consistent across global, organisation and project lists' do
    join_organisation(user, create(:organisation), admin: true)
    ActsAsTenant.with_tenant(organisation) do
      create(:meeting, organisation: organisation, project: project, creator: user)
      create(:ticket, project: project, creator: user)
      create(:note, organisation: organisation, project: project, creator: user)
    end
    ruled = [
      organisation_meetings_path(organisation),
      organisation_project_tickets_path(organisation, project),
      organisation_project_knowledge_index_path(organisation, project),
      organisation_project_meetings_path(organisation, project)
    ]
    reference = nil
    (ruled + [organisation_people_path(organisation), organisation_projects_path(organisation), organisation_memberships_path(organisation), all_people_path]).each do |path|
      visit path
      expect_landed_on(path)
      expect(page).to have_css('main .list-table tbody tr:not([data-ruled-line]), main .people-columns + .people-list > .people-row')
      expect(tab_offsets_from_sidebar['divider']).to eq(0), path
      measured = list_geometry
      guide = measured.delete('guide')
      reference ||= measured
      expect(measured).to eq(reference), path
      expect(measured).to include('gap' => 14, 'heights' => [56, 56])
      expect(measured['header']).to start_with('1px solid ')
      expect(measured['divider']).to start_with('1px solid ')
      expect(measured['header']).not_to eq(measured['divider'])
      unless ruled.include?(path)
        expect_list_ruling
        next
      end

      expect(guide).to eq(["1px solid #{guide_colour(measured['divider'])}", 56, 0]), path
    end
  end
end
