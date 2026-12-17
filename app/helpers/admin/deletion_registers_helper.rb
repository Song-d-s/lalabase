# frozen_string_literal: true

module Admin
  # The list of the deletion register.
  module DeletionRegistersHelper
    COLUMNS = { name: :organisation, filename: :filename, carrier: :carrier, size: :size, deleted: :deleted_at, backup: :backup }.freeze

    def deletion_register_columns
      directory_columns(COLUMNS.keys, default: COLUMNS.keys) { |key| t("admin.deletion_registers.show.table.#{COLUMNS.fetch(key)}") }
    end

    # The choices come from the REGISTER, not from the organisation list. An entry
    # outlives the organisation it concerns, and that is exactly when the proof is
    # requested.
    def deletion_register_filters(organisations, selected)
      [directory_filter(:organisation_id, label: t('admin.deletion_registers.show.table.organisation'),
                                          all: t('admin.deletion_registers.show.all_organisations'), selected: selected,
                                          options: organisations.map { |id, name| [name.presence || id, id] })]
    end

    # The denormalised name, not the one from the organisations table: that row may
    # no longer exist.
    def deletion_register_organisation(record)
      record.organisation_name.presence || t('admin.deletion_registers.show.organisation_unknown')
    end

    def deletion_register_cells(record)
      {
        filename: deletion_register_filename_cell(record),
        carrier: directory_cell(record.record_type.presence || '–'),
        size: directory_cell(number_to_human_size(record.byte_size || 0)),
        # :long, not :short and not admin_moment. The hand-maintained short formats
        # carry no year in EITHER language ("%d %b %H:%M"), and a proof without a
        # year is worthless as proof: the entries live for three years.
        deleted: directory_cell(l(record.deleted_at, format: :long)),
        backup: deletion_register_backup_cell(record)
      }
    end

    private

    # Empty for a carrier that is recorded without its name.
    def deletion_register_filename_cell(record)
      return directory_cell(record.filename) if record.filename.present?

      directory_cell(t('admin.deletion_registers.show.filename_not_recorded'), tone: :muted)
    end

    # Proven and calculated are shown separately. The backup script confirmed the
    # one, the other is an addition.
    def deletion_register_backup_cell(record)
      return directory_cell(t('admin.deletion_registers.show.pending_confirmation'), tone: :attention) unless record.backup_confirmed?

      confirmed = l(record.backup_deleted_at.to_date)
      return directory_cell(confirmed) unless record.backup_expires_at

      expires = t('admin.deletion_registers.show.expires_at', date: l(record.backup_expires_at))
      directory_cell(safe_join([confirmed, tag.small(expires)]), compact: "#{confirmed}, #{expires}")
    end
  end
end
