require "rails"
require "active_record/railtie"
require "action_controller/railtie"

module MinimalRailsApi
  class Application < Rails::Application
    config.load_defaults 8.1
    config.api_only = true
    config.eager_load = true
    config.secret_key_base = "0" * 64
    config.hosts.clear
    config.active_support.deprecation = :stderr
  end
end
