module ActiveStorage
  module Encrypt
    class Entry < ActiveStorage::Record
      self.table_name = "active_storage_encryptions"

      def readonly?
        persisted? || super
      end
    end
  end
end
