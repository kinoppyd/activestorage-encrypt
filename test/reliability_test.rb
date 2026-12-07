require_relative "test_helper"
require "open3"

class ReliabilityTest < StorageTest
  include ActiveSupport::Testing::Assertions

  def setup
    @key = Base64.strict_encode64("t" * 32)
    ActiveStorage::Encrypt.configure(primary: "current", keys: { current: @key })
    @user = User.create!
  end

  def test_separate_rails_process_reads_the_existing_format
    blob = attach(@user.secret, "persistent")
    code = <<~'RUBY'
      require_relative "test/dummy/config/application"
      Rails.application.initialize!
      ActiveStorage::Encrypt.configure(primary: "current", keys: { current: ENV.fetch("TEST_ENCRYPT_KEY") })
      print ActiveStorage::Blob.find(ARGV.fetch(0)).open(&:read)
    RUBY
    output, error, status = Open3.capture3({ "TEST_ENCRYPT_KEY" => @key }, RbConfig.ruby, "-e", code, blob.id.to_s)
    assert status.success?, error
    assert_equal "persistent", output
  end

  def test_post_commit_upload_failure_and_retry
    user = User.new
    blob = attach(user.secret, "retry")
    failing_service = blob.service.dup
    failing_service.define_singleton_method(:upload) { |*| raise IOError, "test outage" }
    blob.define_singleton_method(:service) { failing_service }
    assert_raises(IOError) { user.save! }
    saved = User.find(user.id).secret.blob
    assert saved.encrypted_file?
    refute saved.service.exist?(saved.key)
    saved.upload(StringIO.new("retry"))
    assert_equal "retry", saved.download
    refute_equal "retry", raw_bytes(saved)
  end

  def test_failed_child_insert_rolls_back_parent_attachment_and_blob
    db = ActiveRecord::Base.connection
    db.execute "CREATE TRIGGER fail_entry BEFORE INSERT ON active_storage_encryptions BEGIN SELECT RAISE(ABORT, 'test failure'); END"
    user = User.new
    blob = attach(user.secret, "rollback")
    assert_no_difference [-> { User.count }, -> { ActiveStorage::Blob.count }, -> { ActiveStorage::Attachment.count }] do
      assert_raises(ActiveRecord::StatementInvalid) { user.save! }
    end
    refute blob.service.exist?(blob.key)
  ensure
    db.execute "DROP TRIGGER IF EXISTS fail_entry"
  end

  def test_missing_table_and_unknown_version_fail_closed
    blob = attach(@user.secret, "private")
    entries = ActiveStorage::Encrypt::Entry
    entries.where(blob_id: blob.id).update_all(encryption_version: 99)
    assert_raises(ActiveStorage::Encrypt::Unsupported) { blob.download }
    assert_raises(ActiveStorage::Encrypt::Unsupported) { blob.url }
    entries.transaction do
      entries.connection.rename_table(:active_storage_encryptions, :temporarily_unavailable)
      assert_raises(ActiveRecord::StatementInvalid) { blob.url }
      raise ActiveRecord::Rollback
    end
  end

  def test_large_file_and_range_native_service
    data = SecureRandom.random_bytes(6.megabytes)
    blob = attach(@user.secret, data)
    assert_equal data, blob.open(&:read)
    refute_equal data, raw_bytes(blob)
    if ENV["S3_TEST_ENDPOINT"]
      object = blob.service.bucket.object(blob.key)
      assert_match(/-\d+"?\z/, object.etag)
      assert_equal "application/octet-stream", object.content_type
    end
  end

  def test_parallel_writes_on_one_service
    plain = attach(@user.avatar, "same")
    secret = attach(@user.secret, "same")
    threads = [plain, secret].map do |blob|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection { blob.upload(StringIO.new("same")) }
      end
    end
    threads.each(&:value)
    assert_equal "same", raw_bytes(plain)
    refute_equal "same", raw_bytes(secret)
    assert_equal "same", secret.download
  end

  def test_image_analysis_and_normal_variant
    png = Base64.strict_decode64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABAQAAAAA3bvkkAAAACklEQVQI12NgAAAAAgAB4iG8MwAAAABJRU5ErkJggg==")
    secret = attach(@user.secret, png, filename: "private.png")
    secret.analyze
    assert_equal 1, secret.reload.metadata.fetch("width")
    refute secret.representable?
    ordinary = attach(@user.avatar, png, filename: "ordinary.png")
    assert ordinary.variant(resize_to_limit: [1, 1]).processed.download.present?
  end

  def test_wrong_key_never_releases_plaintext
    blob = attach(@user.secret, "original")
    ActiveStorage::Encrypt.configure(primary: "current", keys: { current: Base64.strict_encode64("w" * 32) })
    assert_raises(ActiveStorage::IntegrityError) { blob.download { flunk "unauthenticated data" } }
  end
end
