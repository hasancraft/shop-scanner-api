# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_18_000002) do
  create_table "active_storage_attachments", force: :cascade do |t|
    t.string "name", null: false
    t.string "record_type", null: false
    t.bigint "record_id", null: false
    t.bigint "blob_id", null: false
    t.datetime "created_at", null: false
    t.index ["blob_id"], name: "index_active_storage_attachments_on_blob_id"
    t.index ["record_type", "record_id", "name", "blob_id"], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", force: :cascade do |t|
    t.string "key", null: false
    t.string "filename", null: false
    t.string "content_type"
    t.text "metadata"
    t.string "service_name", null: false
    t.bigint "byte_size", null: false
    t.string "checksum"
    t.datetime "created_at", null: false
    t.index ["key"], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "active_storage_variant_records", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.string "variation_digest", null: false
    t.index ["blob_id", "variation_digest"], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

  create_table "admin_users", force: :cascade do |t|
    t.string "username", null: false
    t.string "display_name"
    t.string "password_digest", null: false
    t.string "role", default: "regular", null: false
    t.boolean "active", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["username"], name: "index_admin_users_on_username", unique: true
  end

  create_table "barcodes", force: :cascade do |t|
    t.integer "product_id", null: false
    t.string "code", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.decimal "price", precision: 10, scale: 2
    t.string "label"
    t.integer "units", default: 1, null: false
    t.integer "stock", default: 0, null: false
    t.datetime "price_set_at"
    t.index ["code"], name: "index_barcodes_on_code", unique: true
    t.index ["product_id"], name: "index_barcodes_on_product_id"
  end

  create_table "missing_barcodes", force: :cascade do |t|
    t.string "store", null: false
    t.string "code", null: false
    t.integer "scan_count", default: 1, null: false
    t.datetime "first_seen_at", null: false
    t.datetime "last_seen_at", null: false
    t.string "status", default: "open", null: false
    t.integer "resolved_barcode_id"
    t.datetime "resolved_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["store", "code"], name: "index_missing_barcodes_on_store_and_code", unique: true
    t.index ["store", "status", "scan_count"], name: "index_missing_barcodes_on_store_and_status_and_scan_count"
  end

  create_table "products", force: :cascade do |t|
    t.string "name", null: false
    t.string "category", default: "عام", null: false
    t.decimal "price", precision: 10, scale: 2, default: "0.0", null: false
    t.integer "stock", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "store", default: "demo", null: false
    t.datetime "price_set_at"
    t.index ["store", "category"], name: "index_products_on_store_and_category"
    t.index ["store", "id"], name: "index_products_on_store_and_id"
    t.index ["store"], name: "index_products_on_store"
  end

  create_table "sale_items", force: :cascade do |t|
    t.integer "sale_id", null: false
    t.integer "product_id"
    t.integer "barcode_id"
    t.string "name", null: false
    t.string "label"
    t.string "code"
    t.integer "qty", default: 1, null: false
    t.integer "units", default: 1, null: false
    t.decimal "unit_price", precision: 10, scale: 2, default: "0.0", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["barcode_id"], name: "index_sale_items_on_barcode_id"
    t.index ["product_id"], name: "index_sale_items_on_product_id"
    t.index ["sale_id"], name: "index_sale_items_on_sale_id"
  end

  create_table "sales", force: :cascade do |t|
    t.integer "admin_user_id"
    t.string "store", default: "alaila", null: false
    t.decimal "total", precision: 12, scale: 2, default: "0.0", null: false
    t.decimal "paid", precision: 12, scale: 2
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["admin_user_id"], name: "index_sales_on_admin_user_id"
  end

  create_table "store_counters", force: :cascade do |t|
    t.string "store", null: false
    t.integer "internal_code", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["store"], name: "index_store_counters_on_store", unique: true
  end

  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "barcodes", "products"
  add_foreign_key "sale_items", "barcodes", on_delete: :nullify
  add_foreign_key "sale_items", "products"
  add_foreign_key "sale_items", "sales"
  add_foreign_key "sales", "admin_users"
end
