ENV["RAILS_ENV"] = "test"
require "tmpdir"
require "fileutils"
require "securerandom"
TEST_DIR = Dir.mktmpdir("active-storage-encrypt-")
ENV["TEST_DATABASE"] = File.join(TEST_DIR, "test.sqlite3")
ENV["TEST_STORAGE_ROOT"] = File.join(TEST_DIR, "storage")
ENV["TEST_BUCKET"] = "encrypt-test-#{SecureRandom.hex(8)}"
at_exit { FileUtils.remove_entry(TEST_DIR) }
require_relative "dummy/config/application"
Rails.application.initialize!
require "minitest/autorun"
require "active_job/test_helper"

ActiveRecord::Migration.verbose = false
require File.join(Gem.loaded_specs.fetch("activestorage").full_gem_path, "db/migrate/20170806125915_create_active_storage_tables")
require_relative "../lib/generators/active_storage/encrypt/templates/create_active_storage_encryptions"
CreateActiveStorageTables.migrate(:up)
ActiveRecord::Schema.define { create_table(:users) { |t| t.string :name } }
def active_storage_schema
  ActiveRecord::Base.connection.select_rows(<<~SQL)
    SELECT name, sql FROM sqlite_master
    WHERE tbl_name IN ('active_storage_blobs', 'active_storage_attachments', 'active_storage_variant_records')
    ORDER BY name
  SQL
end
SCHEMA_BEFORE_INSTALL = active_storage_schema
LEGACY_KEY = SecureRandom.hex(16)
ActiveStorage::Blob.insert_all!([{ key: LEGACY_KEY, filename: "legacy.txt", byte_size: 6,
  service_name: Rails.configuration.active_storage.service.to_s, content_type: "text/plain",
  checksum: OpenSSL::Digest::MD5.base64digest("legacy"), created_at: Time.now }])
CreateActiveStorageEncryptions.migrate(:up)

service = ActiveStorage::Blob.service
if ENV["S3_TEST_ENDPOINT"]
  service.bucket.create
  Minitest.after_run do
    service.bucket.objects.batch_delete!
    service.bucket.delete
  end
end

class User < ActiveRecord::Base
  has_one_attached :avatar
  has_one_attached :secret, encryption: true
end

class StorageTest < Minitest::Test
  include ActiveJob::TestHelper

  def attach(target, contents, filename: "sample.bin")
    target.attach(io: StringIO.new(contents.b), filename: filename)
    target.blob
  end

  def raw_bytes(blob)
    service = blob.service
    if ENV["S3_TEST_ENDPOINT"]
      service.bucket.object(blob.key).get.body.read
    else
      File.binread(service.path_for(blob.key))
    end
  end
end
