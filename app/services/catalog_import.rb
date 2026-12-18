require "csv"
require "roo"

# Imports products + barcodes from .xlsx or .csv. One row per barcode; rows with the same
# product name are grouped. Headers may be Arabic or English.
class CatalogImport
  ALIASES = {
    name: %w[name product الاسم المنتج اسم_المنتج اسم\ المنتج],
    category: %w[category cat القسم الفئة],
    barcode: %w[barcode code الباركود باركود],
    price: %w[price السعر],
    label: %w[label unit الوحدة الوصف نوع\ الباركود],
    units: %w[units عدد\ الوحدات الوحدات],
    stock: %w[stock qty المخزون الكمية]
  }.freeze
  MAX_ROWS = 5000

  Result = Struct.new(:products_created, :products_updated, :barcodes_saved, :errors, keyword_init: true)

  def self.template_csv
    CSV.generate(force_quotes: false) do |csv|
      csv << %w[name category barcode price label units stock]
      csv << ["شوكولاتة", "سناكس", "6221000000011", "10", "قطعة", "1", "120"]
      csv << ["شوكولاتة", "سناكس", "6221000000028", "55", "علبة", "6", ""]
    end
  end

  def initialize(file_path, filename, store)
    @path, @filename, @store = file_path, filename.to_s, store
  end

  def call
    rows = read_rows
    res = Result.new(products_created: 0, products_updated: 0, barcodes_saved: 0, errors: [])
    return res.tap { |r| r.errors << "الملف فارغ أو بلا صفوف" } if rows.empty?
    header = rows.shift.map { |h| h.to_s.strip.downcase.tr("_", " ") }
    idx = ALIASES.transform_values { |names| names.map { |n| n.tr("_", " ") }.filter_map { |n| header.index(n) }.first }
    return res.tap { |r| r.errors << "لم أجد عمود اسم المنتج (name / الاسم)" } unless idx[:name]
    return res.tap { |r| r.errors << "الحد الأقصى #{MAX_ROWS} صف" } if rows.size > MAX_ROWS

    seen = {}
    rows.each_with_index do |row, i|
      line = i + 2
      get = ->(k) { idx[k] ? row[idx[k]].to_s.strip : "" }
      name = get.(:name)
      next if name.blank? && row.all? { |c| c.to_s.strip.empty? }
      (res.errors << "سطر #{line}: اسم المنتج فارغ"; next) if name.blank?
      begin
        Product.transaction do
          product = Product.in_store(@store).find_by(name: name)
          unless product
            product = Product.new(name: name, store: @store, category: "عام", price: 0, stock: 0)
            res.products_created += 1 unless seen[name]
          else
            res.products_updated += 1 unless seen[name]
          end
          seen[name] = true
          product.category = get.(:category) if get.(:category).present?
          units = get.(:units).present? ? num(get.(:units)).to_i : 1
          price = get.(:price).present? ? num(get.(:price)) : nil
          product.price = price if price && (units <= 1 || product.new_record? && product.price.to_d.zero?)
          product.save!
          code = get.(:barcode).gsub(/\.0\z/, "").gsub(/\s/, "")
          if code.present?
            bc = Barcode.find_or_initialize_by(code: code)
            raise ActiveRecord::RecordInvalid.new(bc.tap { |b| b.errors.add(:code, "مستخدم في منتج آخر") }) if bc.persisted? && bc.product_id != product.id
            bc.product = product
            bc.price = price if price
            bc.label = get.(:label) if get.(:label).present?
            bc.units = [units, 1].max
            # The file is one row per barcode with a stock column, so the count belongs
            # on the variant row (CATALOGUE-SPEC 3.2 and 10).
            bc.stock = num(get.(:stock)).to_i if get.(:stock).present?
            bc.save!
            res.barcodes_saved += 1
          end
        end
      rescue ActiveRecord::RecordInvalid => e
        res.errors << "سطر #{line} (#{name}): #{e.record.errors.full_messages.join('، ')}"
      end
    end
    res
  end

  private

  def num(s) = BigDecimal(s.to_s.tr("٠١٢٣٤٥٦٧٨٩٫,", "0123456789..").gsub(/[^\d.]/, "").presence || "0")

  def read_rows
    case File.extname(@filename).downcase
    when ".xlsx", ".xlsm"
      sheet = Roo::Excelx.new(@path).sheet(0)
      sheet.each_row_streaming(pad_cells: true).map { |r| r.map { |c| c&.value.is_a?(Float) && c.value % 1 == 0 ? c.value.to_i : c&.value } }
    when ".csv"
      CSV.read(@path, encoding: "bom|utf-8")
    else
      raise ArgumentError, "ارفع ملف Excel (.xlsx) أو CSV"
    end
  end
end
