module ActiveStorage
  module Encrypt
    module AttachmentDeclaration
      def has_one_attached(name, encryption: false, **options, &block)
        unless [true, false].include?(encryption)
          raise ArgumentError, "encryption must be true or false"
        end
        super(name, **options) do |reflection|
          reflection.options[:encryption] = true if encryption
          block&.call(reflection)
        end
      end
    end

    module AttachmentChange
      private

      def find_or_build_blob
        blob = super
        required = !!record.attachment_reflections.fetch(name.to_s).options[:encryption]
        if blob.new_record? && required && !attachable.is_a?(ActiveStorage::Blob)
          blob.send(:prepare_encryption)
        elsif blob.encrypted_file? != required
          raise Unsupported, "Blob format does not match #{record.class}##{name}"
        end
        blob
      end
    end
  end
end
