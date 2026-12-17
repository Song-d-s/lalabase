# frozen_string_literal: true

module Projects
  class DefaultAttributeService
    # Shared so the backfill (Projects::BacklogStatusBackfillService) appends the exact
    # same option to existing projects. Appended LAST in the seed on purpose: the first
    # status option is the de-facto default for new tickets (required select, no blank
    # prompt), and new tickets should start as "Neu", not parked in the backlog.
    def self.backlog_status_option
      {
        'value' => 'backlog',
        'labels' => labels('status_options.backlog'),
        'color' => '#94A3B8',
        'system_functions' => [SystemFunctions::Registry::IS_BACKLOG]
      }
    end

    # A field and its options are stored with their label in every language the application
    # speaks, so each member of the project reads their own. The words are in the locale files
    # (services.default_attributes).
    def self.labels(key)
      I18n.available_locales.to_h { |locale| [locale.to_s, I18n.t("services.default_attributes.#{key}", locale: locale)] }
    end

    # The first status option is the de-facto default for new tickets
    # (required select, no blank prompt). Named here — next to the options it
    # belongs to — so programmatic ticket creation (Actors::SeedOnboarding)
    # references the value instead of duplicating the string.
    DEFAULT_STATUS_VALUE = 'new'

    attr_reader :project

    def initialize(project)
      @project = project
    end

    def call
      create_status_attribute
      create_priority_attribute
      self.class.ensure_due_date(project)
    end

    # Idempotent due-date provisioning, shared by new-project setup and the backfill.
    # Reconciliation (never destructive): if a `due_date` attribute already exists but is
    # NOT a date field, log the conflict and skip — overwriting would lose user data.
    # Returns :created / :exists / :conflict.
    def self.ensure_due_date(project)
      existing = project.ticket_attribute_definitions.find_by(name: Ticket::DUE_DATE_KEY)
      if existing
        return :exists if existing.field_type == 'date'

        Rails.logger.warn(
          "[DefaultAttributeService] project=#{project.id} already has a non-date " \
          "'#{Ticket::DUE_DATE_KEY}' attribute (#{existing.field_type}); skipping due-date provisioning"
        )
        return :conflict
      end

      project.ticket_attribute_definitions.create!(
        name: Ticket::DUE_DATE_KEY,
        field_type: 'date',
        labels: labels('due_date'),
        options: { TicketAttributeDefinition::DEADLINE_OPTION_KEY => true },
        position: 3,
        active: true,
        system: true,
        validation_rules: { 'required' => false },
        width: 'half'
      )
      :created
    end

    private

    def create_status_attribute
      return if project.ticket_attribute_definitions.exists?(name: 'status')

      project.ticket_attribute_definitions.create!(
        name: 'status',
        field_type: 'select',
        labels: self.class.labels('status'),
        options: { 'allowed_values' => status_options },
        position: 1,
        active: true,
        system: true,
        validation_rules: { 'required' => true },
        width: 'half'
      )
    end

    def create_priority_attribute
      return if project.ticket_attribute_definitions.exists?(name: 'priority')

      project.ticket_attribute_definitions.create!(
        name: 'priority',
        field_type: 'select',
        labels: self.class.labels('priority'),
        options: { 'allowed_values' => priority_options },
        position: 2,
        active: true,
        system: false,
        validation_rules: { 'required' => false },
        width: 'half'
      )
    end

    def status_options
      [
        {
          'value' => DEFAULT_STATUS_VALUE,
          'labels' => self.class.labels('status_options.new'),
          'color' => '#3B82F6',
          'system_functions' => [SystemFunctions::Registry::IS_NEW]
        },
        {
          'value' => 'in_progress',
          'labels' => self.class.labels('status_options.in_progress'),
          'color' => '#F59E0B',
          'system_functions' => [SystemFunctions::Registry::IS_IN_PROGRESS]
        },
        {
          'value' => 'resolved',
          'labels' => self.class.labels('status_options.resolved'),
          'color' => '#22C55E',
          'system_functions' => [SystemFunctions::Registry::IS_COMPLETED]
        },
        {
          'value' => 'closed',
          'labels' => self.class.labels('status_options.closed'),
          'color' => '#6B7280',
          'system_functions' => [SystemFunctions::Registry::IS_CLOSED]
        },
        self.class.backlog_status_option
      ]
    end

    # `level` drives the signal-bar fill (NeoPriorityBarsComponent): 1=Niedrig … 4=Dringend.
    # Explicit and reorder-independent (the source of truth for bars is the level, not the
    # option position). Existing projects get levels via Projects::PriorityLevelBackfillService.
    def priority_options
      [
        {
          'value' => 'low',
          'labels' => self.class.labels('priority_options.low'),
          'color' => '#93C5FD',
          'level' => 1
        },
        {
          'value' => 'normal',
          'labels' => self.class.labels('priority_options.normal'),
          'color' => '#FCD34D',
          'level' => 2
        },
        {
          'value' => 'high',
          'labels' => self.class.labels('priority_options.high'),
          'color' => '#F97316',
          'system_functions' => [SystemFunctions::Registry::HIGH_PRIORITY],
          'level' => 3
        },
        {
          'value' => 'urgent',
          'labels' => self.class.labels('priority_options.urgent'),
          'color' => '#EF4444',
          'system_functions' => [SystemFunctions::Registry::HIGH_PRIORITY],
          'level' => 4
        }
      ]
    end
  end
end
