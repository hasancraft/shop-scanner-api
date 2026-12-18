# Seeds a store's catalogue from the Open Food Facts export.
#
#   rake catalogue:seed_off                              # alaila store, downloads the nightly export
#   STORE=demo rake catalogue:seed_off                   # another store
#   FILE=/downloads/off.csv.gz rake catalogue:seed_off   # a file already on disk
#   LIMIT=50 rake catalogue:seed_off                     # first 50 usable rows only
#   DRY_RUN=1 rake catalogue:seed_off                    # report counts, write nothing
#
# What it keeps: rows whose countries_tags lists Egypt, plus rows whose barcode starts
# with 622 (Egypt's GS1 prefix), which catches products nobody tagged with a country.
#
# What it writes: one product per barcode, each with a single variant, per section 7 of
# CATALOGUE-SPEC.md. Price stays empty (Open Food Facts carries no retail prices) and so
# does stock; both are the shop's own facts and get filled on the shelf.
#
# Idempotent on the barcode: a code that is already in `barcodes` is skipped, whichever
# store holds it, so re-running never duplicates and never steals a code.
#
# Data: Open Food Facts, https://world.openfoodfacts.org, ODbL licence, attribution
# required. See section 7 of CATALOGUE-SPEC.md.
require "csv"
require "zlib"
require "open-uri"
require "set"

module CatalogueSeed
  OFF_URL = "https://static.openfoodfacts.org/data/en.openfoodfacts.org.products.csv.gz".freeze

  # Arabic categories the shop's admin and app already use, keyed on Open Food Facts tags
  # and on words in the product name. First match wins; nothing matching lands on "عام".
  TAG_CATEGORIES = [
    [/(beverage|waters|soda|juice|drink|coffee|teas?\b|malt|syrup|nectar|smoothie)/i, "مشروبات"],
    [/(dair|milk|yogurt|yoghurt|cheese|butter|cream|labneh|egg)/i, "ألبان"],
    [/(snack|crisp|chip|biscuit|cookie|cake|chocolat|candy|candies|sweet|dessert|bar\b|wafer|popcorn|nuts|honey|jam|ice-cream|confectioner|pastr|waffle)/i, "سناكس"],
    [/(meat|chicken|beef|poultry|fish|seafood|sausage|tuna|salami)/i, "لحوم وأسماك"],
    [/(fruit|vegetable|legume|potato|onion|tomato|salad)/i, "خضروات وفواكه"],
    [/(bread|bakery|flour|pasta|rice|cereal|grocer|noodle|oil|sauce|ketchup|mayonnaise|vinegar|salt|sugar|spice|condiment|pantry|breakfast|ready-meal|canned|preserve|olive|pickle|soup|stock|gelatin|yeast|semolina|couscous|bouillon|dressing|hummus|tahini|molasses)/i, "بقالة"],
    [/(hygiene|beauty|shampoo|soap|toothpaste|deodorant|cosmetic|skin|hair|shaving|oral)/i, "عناية شخصية"],
    [/(cleaning|detergent|household|laundry|dish|tissue|paper-product)/i, "منظفات"],
    [/(baby|infant|toddler)/i, "أطفال"],
    [/(pet|dog|cat-food|animal)/i, "حيوانات أليفة"],
    [/frozen/i, "مجمدات"]
  ].freeze

  NAME_CATEGORIES = [
    [/شاي|قهوة|نسكافيه|كابتشينو|coffee|tea\b|espresso|nescafe|chai|latte/i, "مشروبات"],
    [/عصير|مياه|مياة|كولا|بيبسي|فانتا|مشروب|juice|water|cola|pepsi|sprite|fanta|soda|drink|nectar/i, "مشروبات"],
    [/لبن|حليب|جبن|جبنة|زبادي|زبادى|قشطة|قشده|كريمة|بيض|milk|lait|cheese|fromage|yogurt|yaourt|cream|butter|beurre/i, "ألبان"],
    [/شيبسي|شيبس|بسكويت|بسكوت|شوكولاتة|شوكولاته|شيكولاتة|حلاوة|كيك|مقرمشات|سناكس|بندق|فول سوداني|تمر|عسل|مربى|chips|crisps|biscuit|chocolat|chocolate|cake|candy|wafer|popcorn|honey|jam|gaufre|bonbon/i, "سناكس"],
    [/لحم|فراخ|دجاج|سمك|تونة|سجق|بسطرمة|meat|chicken|fish|tuna|sausage|poulet|thon/i, "لحوم وأسماك"],
    [/زيت|أرز|ارز|مكرونة|مكرونه|سكر|ملح|دقيق|فول|عدس|صلصة|كاتشب|مايونيز|خل|توابل|بهارات|شوربة|rice|riz|pasta|oil|huile|sugar|sucre|salt|sel|flour|farine|sauce|ketchup|vinegar|vinaigre|spice|soup|bouillon|semoule|couscous/i, "بقالة"],
    [/شامبو|صابون|معجون|مزيل|كريم|عناية|shampoo|soap|savon|toothpaste|deodorant|lotion|dentifrice/i, "عناية شخصية"],
    [/منظف|غسيل|كلور|مسحوق|مناديل|ورق|detergent|cleaner|bleach|tissue|papier|lessive|javel/i, "منظفات"],
    [/حفاض|أطفال|اطفال|baby|diaper|couche/i, "أطفال"],
    [/كلاب|قطط|حيوانات|pet|dog|cat\b|chien/i, "حيوانات أليفة"]
  ].freeze

  module_function

  # GS1 mod-10 check digit, for GTIN-8/12/13/14.
  def valid_gtin?(code)
    return false unless code.match?(/\A\d{8}\z/) || code.match?(/\A\d{12,14}\z/)
    sum = code[0..-2].chars.reverse.each_with_index.sum { |ch, i| ch.to_i * (i.even? ? 3 : 1) }
    (10 - sum % 10) % 10 == code[-1].to_i
  end

  def category_for(tags, category_en, name)
    blob = "#{tags} #{category_en}".downcase.tr("-", " ")
    unless blob.strip.empty?
      TAG_CATEGORIES.each { |re, cat| return cat if blob.match?(re) }
    end
    NAME_CATEGORIES.each { |re, cat| return cat if name.match?(re) }
    "عام"
  end

  # A .gz path or URL is decompressed; a plain TSV is read as it is.
  def open_stream(path)
    if path
      File.binread(path, 2) == "\x1f\x8b".b ? Zlib::GzipReader.open(path) : File.open(path, "r:UTF-8")
    else
      io = URI.open(OFF_URL, "User-Agent" => "alaila-catalogue-seed/1.0 (shop-scanner-api)")
      Zlib::GzipReader.new(io)
    end
  end

  def run(store:, file: nil, limit: nil, dry: false)
    unless Product::STORES.include?(store)
      abort "STORE must be one of #{Product::STORES.join(', ')}"
    end

    counts = Hash.new(0)
    seen_codes = Set.new
    known_codes = Barcode.pluck(:code).to_set
    known_names = Product.in_store(store).pluck(:name).to_set

    csv = CSV.new(open_stream(file), col_sep: "\t", headers: true, quote_char: '"', encoding: "UTF-8")
    puts "reading #{file || OFF_URL}#{dry ? ' (dry run)' : ''}"

    csv.each do |row|
      code = row["code"].to_s.strip
      countries = row["countries_tags"].to_s
      next unless countries.include?("en:egypt") || code.start_with?("622")

      counts[:matched] += 1

      if row["states_tags"].to_s.match?(/en:(delete|to-be-deleted)/)
        counts[:skip_deleted] += 1
        next
      end
      if code.empty?
        counts[:skip_no_barcode] += 1
        next
      end
      unless valid_gtin?(code)
        counts[:skip_bad_barcode] += 1
        next
      end
      next if seen_codes.include?(code)
      seen_codes << code

      name = row["product_name"].to_s.squeeze(" ").strip
      if name.empty?
        counts[:skip_no_name] += 1
        next
      end
      if name == code || !name.match?(/[[:alpha:]]/)
        counts[:skip_name_is_code] += 1
        next
      end
      if name.length < 2
        counts[:skip_name_too_short] += 1
        next
      end

      if known_codes.include?(code)
        counts[:skip_exists] += 1
        next
      end

      # Seeding makes one product per barcode (spec 7.1). A name already used in this
      # store gets the brand appended, so two unrelated "Chips" stay two products.
      if known_names.include?(name)
        brand = row["brands"].to_s.split(",").first.to_s.strip
        name = brand.present? ? "#{name} - #{brand}" : "#{name} #{row['quantity']}".strip
      end

      category = category_for(row["categories_tags"].to_s, row["categories_en"].to_s, name)
      quantity = row["quantity"].to_s.squeeze(" ").strip

      unless dry
        product = Product.create!(store: store, name: name[0, 120], category: category, price: 0, stock: 0)
        product.barcodes.create!(code: code, label: quantity[0, 60].presence, units: 1)
        known_codes << code
        known_names << product.name
      end

      counts[:created] += 1
      break if limit && counts[:created] >= limit
    end

    puts counts.sort_by { |k, _| k.to_s }.map { |k, v| "#{k}: #{v}" }.join("\n")
    puts dry ? "dry run: nothing written" : "done"
    counts
  end
end

namespace :catalogue do
  desc "Seed a store from the Open Food Facts export (Egyptian rows only)"
  task seed_off: :environment do
    CatalogueSeed.run(
      store: ENV.fetch("STORE", "alaila"),
      file: ENV["FILE"].presence,
      limit: ENV["LIMIT"]&.to_i,
      dry: ENV["DRY_RUN"].present?
    )
  end
end
