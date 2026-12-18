module Api
  # Read-only, plus the one public write: recording a barcode the catalogue is missing.
  class ProductsController < ActionController::API
    before_action :cors

    ALLOWED_ORIGINS = (ENV["CORS_ORIGINS"].to_s.split(",").map(&:strip).reject(&:blank?) |
      ["https://shop-scanner-app.pages.dev", "https://alaila-market.pages.dev", "https://alaila.strivinglearner.systems", "http://localhost:8080", "http://127.0.0.1:8080"]).freeze

    # Throttle on recording only (CATALOGUE-SPEC 5.3): a device records at most 10
    # distinct misses an hour and an IP at most 30. The scan itself is never affected.
    DEVICE_LIMIT = 10
    IP_LIMIT = 30
    MAX_IMAGE_BYTES = 400.kilobytes
    IMAGE_TYPES = %w[image/jpeg image/jpg].freeze

    # Page size for callers that ask for paging. A caller that sends no limit still gets
    # the whole list, which is what the current storefront does.
    DEFAULT_LIMIT = 60
    MAX_LIMIT = 500

    # v1 (portfolio demo store) and v2 (customer store) share the code; the route picks the store.
    def index
      base = Product.in_store(store)
      base = base.where(category: params[:cat]) if params[:cat].present? && params[:cat] != "الكل"
      base = base.search(params[:q]) if params[:q].present?
      total = base.count

      limit = params[:limit].to_i
      limit = DEFAULT_LIMIT if params[:limit].present? && limit <= 0
      limit = MAX_LIMIT if limit > MAX_LIMIT
      page = [params[:page].to_i, 1].max
      rows = base.select(:id, :name, :category, :price, :store).includes(:barcodes).order(:id)
      rows = rows.limit(limit).offset((page - 1) * limit) if limit.positive?

      response.set_header("X-Total-Count", total.to_s)
      response.set_header("X-Page", page.to_s)
      response.set_header("X-Per-Page", (limit.positive? ? limit : total).to_s)
      render json: rows.map { |p| v2? ? p.as_api_v2 : p.as_api }
    end

    def show
      p = Product.in_store(store).includes(:barcodes).find(params[:id])
      render json: (v2? ? p.as_api_v2 : p.as_api)
    end

    def by_barcode
      code = normalize_code(params[:code])
      bc = Barcode.joins(:product).where(products: { store: store }).includes(product: :barcodes).find_by(code: code)
      bc ? render(json: (v2? ? bc.product.as_api_v2 : bc.product.as_api)) : render(json: { error: "not_found" }, status: :not_found)
    end

    # POST /api/v2/barcodes/:code/misses
    # The customer app reports a code the catalogue does not have. Never an error the app
    # could surface: every answer is 200 and carries `recorded`.
    def record_miss
      code = normalize_code(params[:code])
      return render(json: { code: code, recorded: false }) if code.blank? || !app_origin?
      return render(json: { code: code, recorded: false }) if in_catalogue?(code)

      if throttled?(code)
        return render(json: { code: code, recorded: false, throttled: true })
      end

      image, rejected = accepted_image
      row = MissingBarcode.record!(store: store, code: code, image: image)
      body = { code: code, count: row.scan_count, recorded: true }
      body[:image_rejected] = true if rejected
      render json: body
    rescue ActiveRecord::RecordInvalid => e
      Rails.logger.warn("miss not recorded: #{e.message}")
      render json: { code: code, recorded: false }
    end

    private

    def v2? = params[:v] == "2"
    def store = v2? ? "alaila" : "demo"

    def normalize_code(raw)
      code = raw.to_s.gsub(/\s/, "")
      code = "0#{code}" if code.match?(/\A\d{12}\z/)
      code
    end

    # Only the app itself records misses; anything else is ignored without an error.
    def app_origin?
      origin = request.headers["Origin"].presence || request.headers["HTTP_ORIGIN"].presence
      origin.present? && ALLOWED_ORIGINS.include?(origin)
    end

    def in_catalogue?(code)
      Barcode.joins(:product).where(products: { store: store }).exists?(code: code)
    end

    # A code already counted this hour does not count again against the limit, so a
    # repeat scan of the same item keeps working.
    def throttled?(code)
      hour = Time.current.strftime("%Y%m%d%H")
      device = params[:device].presence || request.headers["X-Device-Id"].presence
      if device.present?
        key = "miss:device:#{device}:#{hour}"
        seen = Array(Rails.cache.read(key))
        return false if seen.include?(code)
        return true if seen.size >= DEVICE_LIMIT
        Rails.cache.write(key, seen + [code], expires_in: 1.hour)
      end

      key = "miss:ip:#{request.remote_ip}:#{hour}"
      seen = Array(Rails.cache.read(key))
      return false if seen.include?(code)
      return true if seen.size >= IP_LIMIT
      Rails.cache.write(key, seen + [code], expires_in: 1.hour)
      false
    end

    # A frame that is too large or not a JPEG is dropped and the miss still records.
    def accepted_image
      img = params[:image]
      return [nil, false] if img.blank?
      return [nil, true] unless img.respond_to?(:tempfile)
      return [nil, true] if img.size.to_i > MAX_IMAGE_BYTES
      return [nil, true] unless IMAGE_TYPES.include?(img.content_type.to_s)
      [img, false]
    end

    def cors
      origin = request.headers["Origin"]
      if ALLOWED_ORIGINS.include?(origin)
        response.set_header("Access-Control-Allow-Origin", origin)
        response.set_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
        response.set_header("Access-Control-Allow-Headers", "Content-Type, X-Device-Id")
      end
      response.set_header("Vary", "Origin")
      response.set_header("Cache-Control", "public, max-age=30")
    end
  end
    end
