require_relative "test_helper"

class AttachmentTest < StorageTest
  def setup
    ActiveStorage::Encrypt.configure(primary: "test", keys: { "test" => Base64.strict_encode64("k" * 32) })
    @user = User.create!
  end

  def test_raw_storage_and_reloaded_blob
    data = "private\0file".b
    plain = attach(@user.avatar, data)
    secret = attach(@user.secret, data)
    assert_equal plain.service_name, secret.service_name
    assert_equal data, raw_bytes(plain)
    refute_equal data, raw_bytes(secret)
    assert_equal plain.checksum, secret.checksum
    assert_equal data.bytesize, secret.byte_size
    assert_equal data, @user.reload.secret.download
    assert_equal data, ActiveStorage::Blob.find(secret.id).open(&:read)
    assert_equal data, secret.enum_for(:download).to_a.join
    assert_equal "", attach(@user.secret, "").download
  end

  def test_plaintext_and_encrypted_blobs_cannot_cross_attachment_policies
    plain = attach(@user.avatar, "public")
    secret = attach(@user.secret, "private")
    [plain.signed_id, plain].each do |value|
      assert_raises(ActiveStorage::Encrypt::Unsupported) { @user.secret.attach(value) }
    end
    assert_raises(ActiveStorage::Encrypt::Unsupported) { @user.avatar.attach(secret) }
    assert_equal "private", @user.reload.secret.download
  end

  def test_upload_retry_validates_the_original_digest
    secret = attach(@user.secret, "first")
    original = raw_bytes(secret)
    assert_raises(ActiveStorage::IntegrityError) { secret.upload(StringIO.new("other")) }
    assert_equal original, raw_bytes(secret)
    secret.upload(StringIO.new("first"))
    refute_equal original, raw_bytes(secret)
    assert_equal "first", secret.download
  end

  def test_declaration_preserves_standard_options_and_validates_encryption
    model = Class.new(ActiveRecord::Base) { self.table_name = "users" }
    service_name = Rails.configuration.active_storage.service
    yielded = nil
    model.has_one_attached(:file, encryption: false, dependent: :purge, service: service_name) { |r| yielded = r }
    reflection = model.reflect_on_attachment(:file)
    assert_same reflection, yielded
    assert_equal service_name, reflection.options[:service_name]
    assert_equal :purge, reflection.options[:dependent]
    refute reflection.options[:encryption]
    assert_raises(ArgumentError) { model.has_one_attached(:invalid, encryption: "true") }
  end

  def test_replacing_an_attachment_keeps_its_format_and_fresh_nonce
    first = attach(@user.secret, "same")
    second = attach(@user.secret, "same")
    refute_equal first.key, second.key
    refute_equal raw_bytes(first), raw_bytes(second)
    assert_equal second.id, @user.reload.secret.blob.id
    @user.secret.purge
    refute ActiveStorage::Encrypt::Entry.exists?(blob_id: second.id)
  end

  def test_authentication_failure_never_yields_and_tempfiles_are_removed
    blob = attach(@user.secret, "classified")
    valid = raw_bytes(blob)
    [valid.byteslice(0...-1), valid.dup.tap { |bytes| bytes.setbyte(-1, bytes.getbyte(-1) ^ 1) }].each do |damaged|
      blob.service.upload(blob.key, StringIO.new(damaged))
      Dir.mktmpdir do |dir|
        assert_raises(ActiveStorage::IntegrityError) { blob.open(tmpdir: dir) { flunk "unexpected plaintext" } }
        assert_empty Dir.children(dir)
        assert_raises(ActiveStorage::IntegrityError) { blob.download { flunk "unexpected chunk" } }
      end
    end
  end

  def test_rollback_and_shared_blob_lifecycle
    entry = ActiveStorage::Encrypt::Entry
    count = entry.count
    User.transaction do
      user = User.new
      blob = attach(user.secret, "rollback")
      user.save!
      assert_equal count + 1, entry.count
      refute blob.service.exist?(blob.key)
      raise ActiveRecord::Rollback
    end
    assert_equal count, entry.count
    shared = attach(@user.secret, "shared")
    second = User.create!
    second.secret.attach(shared.signed_id)
    assert_raises(ActiveRecord::RecordNotUnique) { entry.create!(blob_id: shared.id, encryption_version: 1) }
    @user.secret.purge
    assert entry.exists?(blob_id: shared.id)
    assert_equal "shared", second.secret.download
    perform_enqueued_jobs(only: ActiveStorage::PurgeJob) { second.secret.purge_later }
    refute entry.exists?(blob_id: shared.id)
    refute shared.service.exist?(shared.key)
  end
end
