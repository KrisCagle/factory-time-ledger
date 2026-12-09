# lib/attribution and lib/metrics are plain Ruby kept out of autoloading so their tests
# can run without Rails. Load them once here.
require Rails.root.join("lib/attribution/engine").to_s
require Rails.root.join("lib/attribution/factory_time").to_s
require Rails.root.join("lib/metrics/ticket_report").to_s
