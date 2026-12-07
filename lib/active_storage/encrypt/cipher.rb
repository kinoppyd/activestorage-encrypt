require "openssl"
require "base64"
require "securerandom"

module ActiveStorage
  module Encrypt
    class ConfigurationError < StandardError; end
    class Unsupported < StandardError; end

    # v1: magic/version, one byte of key-ID length, key ID, nonce, ciphertext, tag.
    # The complete header and the immutable storage key are GCM associated data.
    class Cipher
      MAGIC = "ASE\x01".b.freeze
      NONCE_BYTES = 12
      TAG_BYTES = 16
      CHUNK = 1024 * 1024
      MAX_BYTES = (1 << 36) - 32 # GCM limit for one message

      def initialize(primary:, keys:)
        @keys = keys.to_h.transform_keys(&:to_s).transform_values do |encoded|
          bytes = Base64.strict_decode64(encoded.to_s)
          raise ConfigurationError, "AES keys must contain 32 bytes" unless bytes.bytesize == 32
          bytes.freeze
        end.freeze
        @primary = primary.to_s.dup.freeze
        unless @keys.key?(@primary) && @keys.keys.all? { |id| /\A[a-zA-Z0-9_.-]{1,64}\z/.match?(id) }
          raise ConfigurationError, "Invalid primary key or key ID"
        end
      rescue ArgumentError
        raise ConfigurationError, "Invalid Base64 key"
      end

      def encrypt(input, output, storage_key:, checksum:, size:)
        raise Unsupported, "File exceeds v1 size limit" if size > MAX_BYTES
        nonce = SecureRandom.random_bytes(NONCE_BYTES)
        header = MAGIC + [@primary.bytesize].pack("C") + @primary + nonce
        aes = OpenSSL::Cipher.new("aes-256-gcm").encrypt
        aes.key = @keys.fetch(@primary)
        aes.iv = nonce
        aes.auth_data = header + storage_key.b
        output.write(header)
        digest = OpenSSL::Digest::MD5.new
        count = 0
        input.rewind
        while (chunk = input.read(CHUNK))
          count += chunk.bytesize
          raise ActiveStorage::IntegrityError if count > size
          digest.update(chunk)
          output.write(aes.update(chunk))
        end
        raise ActiveStorage::IntegrityError unless count == size && digest.base64digest == checksum
        output.write(aes.final)
        output.write(aes.auth_tag(TAG_BYTES))
        output.rewind
      end

      # output must be private to the caller until this method succeeds.
      def decrypt(input, output, storage_key:, checksum:, size:)
        input.rewind
        raise ActiveStorage::IntegrityError unless input.read(MAGIC.bytesize) == MAGIC
        length = input.read(1)&.unpack1("C")
        raise ActiveStorage::IntegrityError unless (1..64).cover?(length)
        id = input.read(length)
        key = @keys.fetch(id) { raise ConfigurationError, "Decryption key unavailable" }
        nonce = input.read(NONCE_BYTES)
        start = input.pos
        unless nonce&.bytesize == NONCE_BYTES && size.between?(0, MAX_BYTES) && input.size == start + size + TAG_BYTES
          raise ActiveStorage::IntegrityError
        end
        aes = OpenSSL::Cipher.new("aes-256-gcm").decrypt
        aes.key = key
        aes.iv = nonce
        input.seek(-TAG_BYTES, IO::SEEK_END)
        aes.auth_tag = input.read(TAG_BYTES)
        aes.auth_data = MAGIC + [length].pack("C") + id + nonce + storage_key.b
        input.seek(start)
        remaining = size
        digest = OpenSSL::Digest::MD5.new
        while remaining.positive?
          chunk = input.read([CHUNK, remaining].min)
          plain = aes.update(chunk)
          output.write(plain)
          digest.update(plain)
          remaining -= chunk.bytesize
        end
        tail = aes.final
        output.write(tail)
        digest.update(tail)
        raise ActiveStorage::IntegrityError unless digest.base64digest == checksum
        output.rewind
      rescue OpenSSL::Cipher::CipherError
        raise ActiveStorage::IntegrityError, "Invalid encrypted file"
      end
    end

    def self.configure(primary:, keys:)
      @cipher = Cipher.new(primary: primary, keys: keys)
    end

    def self.cipher
      @cipher || raise(ConfigurationError, "Configure the ActiveStorage::Encrypt keyring")
    end
  end
end
