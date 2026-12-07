class CreateActiveStorageEncryptions < ActiveRecord::Migration[8.1]
  def change
    # Match the installed schema, including applications with UUID primary keys.
    reference = connection.columns(:active_storage_attachments).find { |column| column.name == "blob_id" }
    create_table :active_storage_encryptions do |t|
      t.references :blob, type: reference.type, limit: reference.limit, null: false,
        index: { unique: true }, foreign_key: { to_table: :active_storage_blobs, on_delete: :cascade }
      t.integer :encryption_version, null: false
    end
  end
end
