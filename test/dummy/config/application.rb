require "rails"
require "active_record/railtie"
require "action_controller/railtie"
require "active_storage/encrypt"

module Dummy
  class Application < Rails::Application
    config.root = File.expand_path("..", __dir__)
    config.load_defaults 8.1
    config.eager_load = false
    config.secret_key_base = "test-only-" * 12
    config.logger = Logger.new(File::NULL)
    config.hosts.clear
    config.action_controller.allow_forgery_protection = false
    config.active_job.queue_adapter = :test
    config.active_storage.service = ENV["S3_TEST_ENDPOINT"] ? :s3 : :local
    config.active_storage.service_configurations = {
      local: { service: "Disk", root: ENV.fetch("TEST_STORAGE_ROOT") },
      s3: { service: "S3", endpoint: ENV["S3_TEST_ENDPOINT"], bucket: ENV["TEST_BUCKET"],
        region: "us-east-1", access_key_id: "test", secret_access_key: "test",
        force_path_style: true, upload: { multipart_threshold: 5.megabytes } }
    }
  end
end
