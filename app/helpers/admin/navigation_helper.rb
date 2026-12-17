# frozen_string_literal: true

module Admin
  # The entries of the admin menu (admin/common/_navigation).
  module NavigationHelper
    # One entry. It is marked on every page of its controllers, so a user's own
    # page still says where one stands. `only`/`except` name an action where two
    # entries share a controller.
    def admin_navigation_item(key, path:, icon:, controllers: key.to_s, only: nil, except: nil)
      active = Array(controllers).include?(controller_name) &&
               (only.nil? || action_name == only) && action_name != except
      render 'common/navigation_item', name: t("views.admin.navigation.#{key}"), path: path, icon: "bi bi-#{icon}",
                                       active: active, aria_current: ('page' if active)
    end
  end
end
