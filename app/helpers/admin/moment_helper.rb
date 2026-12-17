# frozen_string_literal: true

module Admin
  # A point in time in the admin area. It knows no time zone of its operator, so a
  # clock here would be UTC and wrong for most: how long ago within a day, and the
  # date before that.
  module MomentHelper
    def admin_moment(time)
      return l(time.to_date) if time < 1.day.ago

      t('views.common.relative_time_ago', time: time_ago_in_words(time))
    end

    # The moment in a row, with the second it was in its title.
    def admin_moment_tag(time)
      tag.span(admin_moment(time), title: admin_timestamp(time))
    end

    # Where the second counts (how long a mail was on its way). The clock names its
    # zone, so it is not taken for the operator's own.
    def admin_timestamp(time)
      time = time.utc
      "#{l(time.to_date)}, #{time.strftime('%H:%M:%S')} UTC"
    end
  end
end
