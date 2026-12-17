# frozen_string_literal: true

module Admin
  # Renders whatever is registered for a named slot of the instance admin, and
  # nothing when nobody registered. The slots and the reason they exist:
  # Lalabase::AdminExtensions.
  module ExtensionsHelper
    def admin_extension_slot(slot, **locals)
      partials = Lalabase::AdminExtensions.partials_for(slot)
      safe_join(partials.map { |partial| render(partial: partial, locals: locals) })
    end
  end
end
