require_relative "test_helper"

class MigrationTest < StorageTest
  def test_installation_preserves_active_storage
    connection = ActiveRecord::Base.connection
    assert_equal SCHEMA_BEFORE_INSTALL, active_storage_schema
    assert_equal "legacy.txt", ActiveStorage::Blob.find_by!(key: LEGACY_KEY).filename.to_s
    assert_equal "existing avatar", raw_bytes(attach(User.create!.avatar, "existing avatar"))
    assert connection.index_exists?(:active_storage_encryptions, :blob_id, unique: true)
    assert_equal :cascade, connection.foreign_keys(:active_storage_encryptions).first.on_delete
  end
end
