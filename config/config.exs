# This file is responsible for configuring your umbrella
# and **all applications** and their dependencies with the
# help of the Config module.
#
# Note that all applications in your umbrella share the
# same configuration and dependencies, which is why they
# all use the same configuration file. If you want different
# configurations or dependencies per app, it is best to
# move said applications out of the umbrella.
import Config

# Sample configuration:
#
#     config :logger, :default_handler,
#       level: :info
#
#     config :logger, :default_formatter,
#       format: "$date $time [$level] $metadata$message\n",
#       metadata: [:user_id]
#

# The optional Money extension performs no exchange-rate lookups.
if Mix.Project.config()[:app] in [nil, :boxic_money] and
     File.dir?(Path.expand("../apps/boxic_money", __DIR__)) do
  config :ex_money, auto_start_exchange_rate_service: false
end
