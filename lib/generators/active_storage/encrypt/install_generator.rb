require "rails/generators/active_record"

module ActiveStorage
  module Encrypt
    class InstallGenerator < Rails::Generators::Base
      include Rails::Generators::Migration
      namespace "active_storage:encrypt:install"
      source_root File.expand_path("templates", __dir__)

      def self.next_migration_number(dirname)
        ActiveRecord::Generators::Base.next_migration_number(dirname)
      end

      def copy_migration
        migration_template "create_active_storage_encryptions.rb", "db/migrate/create_active_storage_encryptions.rb"
      end
    end
  end
end
