require_relative "test_helper"
require "active_storage/encrypt/cipher"

class CipherTest < Minitest::Test
  FIXTURE = "QVNFAQR0ZXN0AAECAwQFBgcICQoL7qJLJnWP6mdbF6a6GUJRg5Lrvk90HG8="
  def setup
    @keys = { "test" => Base64.strict_encode64("\0" * 32), "next" => Base64.strict_encode64("k" * 32) }
    @cipher = ActiveStorage::Encrypt::Cipher.new(primary: "next", keys: @keys)
    @args = { storage_key: "blob-key", size: 7, checksum: OpenSSL::Digest::MD5.base64digest("fixture") }
  end

  def test_v1_fixture_remains_readable_after_rotation
    out = StringIO.new("".b)
    @cipher.decrypt(StringIO.new(Base64.decode64(FIXTURE)), out, **@args)
    assert_equal "fixture", out.read
  end

  def test_new_writes_use_fresh_nonces_and_authenticate_the_blob_identity
    first, second = 2.times.map do
      out = StringIO.new("".b)
      @cipher.encrypt(StringIO.new("fixture"), out, **@args)
      out.string
    end
    refute_equal first, second
    assert_raises(ActiveStorage::IntegrityError) do
      @cipher.decrypt(StringIO.new(first), StringIO.new("".b), **@args.merge(storage_key: "different"))
    end
  end

  def test_rejects_missing_or_invalid_keys
    [ {}, { "next" => "a" }, { "next" => Base64.strict_encode64("short") } ].each do |keys|
      assert_raises(ActiveStorage::Encrypt::ConfigurationError) { ActiveStorage::Encrypt.configure(primary: "next", keys: keys) }
    end
    cipher = ActiveStorage::Encrypt::Cipher.new(primary: "next", keys: @keys.slice("next"))
    assert_raises(ActiveStorage::Encrypt::ConfigurationError) do
      cipher.decrypt(StringIO.new(Base64.decode64(FIXTURE)), StringIO.new("".b), **@args)
    end
  end
end
