module ActiveStorage
  module Encrypt
    module BlobAccess
      %i[url service_url_for_direct_upload service_headers_for_direct_upload download_chunk].each do |operation|
        define_method(operation) do |*args, **options, &block|
          raise Unsupported, "#{operation} is disabled for encrypted files" if encrypted_file?
          super(*args, **options, &block)
        end
      end

      def variable?
        !encrypted_file? && super
      end

      def previewable?
        !encrypted_file? && super
      end

      # Rails' class-level compose delegates here with raw storage keys.
      def compose(keys)
        sources = ActiveStorage::Blob.where(key: keys).select(:id)
        if encrypted_file? || Entry.where(blob_id: sources).exists?
          raise Unsupported, "Cannot compose encrypted blobs"
        end
        super
      end

      private

      def analyzer_class
        candidate = super
        return candidate unless encrypted_file?
        # Stock analyzers consume blob.open. Third-party analyzers may use raw
        # service URLs or upload extracted data outside the application.
        allowed = [ActiveStorage::Analyzer::ImageAnalyzer::Vips, ActiveStorage::Analyzer::ImageAnalyzer::ImageMagick,
          ActiveStorage::Analyzer::VideoAnalyzer, ActiveStorage::Analyzer::AudioAnalyzer]
        allowed.include?(candidate) ? candidate : ActiveStorage::Analyzer::NullAnalyzer
      end
    end

    module StandardDelivery
      private

      def set_blob
        super
        if @blob&.encrypted_file?
          no_store
          head :not_found
        end
      end
    end

    module FileField
      def render
        if @options["data-direct-upload-url"] && @object&.class&.respond_to?(:reflect_on_attachment)
          reflection = @object.class.reflect_on_attachment(@method_name)
          raise Unsupported, "Use a server upload for #{@method_name}" if reflection&.options&.fetch(:encryption, false)
        end
        super
      end
    end
  end
end
