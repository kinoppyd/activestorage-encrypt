require "tempfile"

module ActiveStorage
  module Encrypt
    module BlobIO
      def encrypted_file?
        return !!@prepare_encryption if new_record?

        version = Entry.where(blob_id: id).pick(:encryption_version)
        case version
        when nil then false
        when 1 then true
        else raise Unsupported, "Unknown encryption format #{version}"
        end
      end

      def upload(io, **options)
        return super unless encrypted_file?
        # A retry must match the saved digest even if invoked via Blob#upload.
        upload_without_unfurling(io)
      end

      def upload_without_unfurling(io)
        return super unless encrypted_file?
        raise Unsupported, "Save the blob before uploading" unless persisted?
        Tempfile.create("active-storage-ciphertext", binmode: true) do |ciphertext|
          Encrypt.cipher.encrypt(io, ciphertext, storage_key: key, checksum: checksum, size: byte_size)
          digest = compute_checksum_in_chunks(ciphertext)
          service.upload(key, ciphertext, checksum: digest, **service_metadata)
        end
      end

      def open(tmpdir: nil)
        return super unless encrypted_file?
        Tempfile.create(["ActiveStorage-#{id}-", filename.extension_with_delimiter], tmpdir, binmode: true) do |plain|
          Tempfile.create("active-storage-ciphertext", tmpdir, binmode: true) do |ciphertext|
            service.download(key) { |chunk| ciphertext.write(chunk) }
            Encrypt.cipher.decrypt(ciphertext, plain, storage_key: key, checksum: checksum, size: byte_size)
          end
          yield plain
        end
      end

      def download
        return super unless encrypted_file?
        open do |plain|
          return plain.read unless block_given?
          while (chunk = plain.read(Cipher::CHUNK))
            yield chunk
          end
        end
      end

      private

      def prepare_encryption
        unless %w[ActiveStorage::Service::DiskService ActiveStorage::Service::S3Service].include?(service.class.name)
          raise Unsupported, "Encrypted uploads require Disk or S3"
        end
        Encrypt.cipher
        @prepare_encryption = true
      end

      def persist_encryption_entry
        Entry.create!(blob_id: id, encryption_version: 1) if @prepare_encryption
      end

      def service_metadata
        encrypted_file? ? { content_type: "application/octet-stream" } : super
      end
    end
  end
end
