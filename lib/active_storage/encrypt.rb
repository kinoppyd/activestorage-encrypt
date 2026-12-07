require "active_storage/engine"
require_relative "encrypt/version"
require_relative "encrypt/cipher"
require_relative "encrypt/attachment_policy"
require_relative "encrypt/blob_io"
require_relative "encrypt/access_policy"

module ActiveStorage
  module Encrypt
    class Engine < ::Rails::Engine
      initializer "active_storage_encrypt.attachments", after: "active_storage.attached" do
        ActiveSupport.on_load(:active_record) { singleton_class.prepend(AttachmentDeclaration) }
        ActiveStorage::Attached::Changes::CreateOne.prepend(AttachmentChange)
        ActiveSupport.on_load(:active_storage_blob) do
          prepend BlobIO
          prepend BlobAccess
          singleton_class.prepend(BlobComposition)
          after_create :persist_encryption_entry
        end
      end

      config.to_prepare do
        [ActiveStorage::Blobs::RedirectController, ActiveStorage::Blobs::ProxyController,
          ActiveStorage::Representations::BaseController].each { |controller| controller.prepend(StandardDelivery) }
        ActionView::Helpers::Tags::FileField.prepend(FileField)
      end
    end
  end
end
