# Catalogue scan flow (CATALOGUE-SPEC.md sections 3 and 4):
# per-variant stock, price set dates, the missing-barcode queue, the internal code
# counter, and the Active Storage tables the queue frames and product photos need.
class CatalogueScanFlow < ActiveRecord::Migration[8.1]
  def up
    add_column :barcodes, :stock, :integer, null: false, default: 0
    add_column :barcodes, :price_set_at, :datetime
    add_column :products, :price_set_at, :datetime

    create_table :missing_barcodes do |t|
      t.string :store, null: false
      t.string :code, null: false
      t.integer :scan_count, null: false, default: 1
      t.datetime :first_seen_at, null: false
      t.datetime :last_seen_at, null: false
      t.string :status, null: false, default: "open"
      t.integer :resolved_barcode_id
      t.datetime :resolved_at
      t.timestamps
    end
    add_index :missing_barcodes, %i[store code], unique: true
    add_index :missing_barcodes, %i[store status scan_count]

    create_table :store_counters do |t|
      t.string :store, null: false
      t.integer :internal_code, null: false, default: 0
      t.timestamps
    end
    add_index :store_counters, :store, unique: true

    create_table :active_storage_blobs do |t|
      t.string :key, null: false
      t.string :filename, null: false
      t.string :content_type
      t.text :metadata
      t.string :service_name, null: false
      t.bigint :byte_size, null: false
      t.string :checksum
      t.datetime :created_at, null: false
      t.index [:key], unique: true
    end

    create_table :active_storage_attachments do |t|
      t.string :name, null: false
      t.string :record_type, null: false
      t.bigint :record_id, null: false
      t.bigint :blob_id, null: false
      t.datetime :created_at, null: false
      t.index :blob_id
      t.index %i[record_type record_id name blob_id], name: :index_active_storage_attachments_uniqueness, unique: true
    end
    add_foreign_key :active_storage_attachments, :active_storage_blobs, column: :blob_id

    create_table :active_storage_variant_records do |t|
      t.bigint :blob_id, null: false
      t.string :variation_digest, null: false
      t.index %i[blob_id variation_digest], name: :index_active_storage_variant_records_uniqueness, unique: true
    end
    add_foreign_key :active_storage_variant_records, :active_storage_blobs, column: :blob_id

    # Move each product's existing count onto its variants: the first variant by id takes
    # the whole count, so the totals the shop already sees do not change. A product with
    # no variant at all keeps its count on the product row and is listed here instead of
    # losing it silently.
    say_with_time "moving product stock onto variants" do
      orphans = []
      select_all("SELECT id, stock FROM products WHERE stock > 0").each do |row|
        variant = select_one("SELECT id FROM barcodes WHERE product_id = #{row['id'].to_i} ORDER BY id LIMIT 1")
        if variant
          execute("UPDATE barcodes SET stock = #{row['stock'].to_i} WHERE id = #{variant['id'].to_i}")
        else
          orphans << row["id"].to_i
        end
      end
      say "products with stock but no variant, count left on the product row: #{orphans.inspect}" if orphans.any?
    end
  end

  def down
    drop_table :active_storage_variant_records
    drop_table :active_storage_attachments
    drop_table :active_storage_blobs
    drop_table :store_counters
    drop_table :missing_barcodes
    remove_column :products, :price_set_at
    remove_column :barcodes, :price_set_at
    remove_column :barcodes, :stock
  end
end
