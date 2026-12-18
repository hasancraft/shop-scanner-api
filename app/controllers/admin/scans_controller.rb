module Admin
  # The shelf flow (CATALOGUE-SPEC section 4): one screen that takes a scanned code and
  # sends the worker either to the product it belongs to or to an empty form for it, plus
  # the queue of codes customers asked for that the shop has not entered yet.
  class ScansController < BaseController
    def show
      return resolve if params[:code].present?
      @missing_count = MissingBarcode.in_store(current_store).open_rows.count
    end

    # GET /admin/scan/:code  (also reached from the scan screen's form)
    def resolve
      code = normalize(params[:code])
      if code.blank?
        return redirect_to(admin_scan_path, alert: "أدخل الباركود أولاً")
      end

      variant = Barcode.joins(:product).where(products: { store: current_store }).find_by(code: code)
      if variant
        redirect_to edit_admin_product_path(variant.product_id, variant: variant.id)
      else
        redirect_to new_admin_product_path(code: code, from_scan: 1)
      end
    end

    # GET /admin/missing
    def queue
      @missing_count = MissingBarcode.in_store(current_store).open_rows.count
      @rows = MissingBarcode.in_store(current_store).open_rows.by_demand.limit(200)
    end

    # POST /admin/missing/:id/ignore
    def ignore
      return head :forbidden unless current_admin.super?
      row = MissingBarcode.in_store(current_store).find(params[:id])
      row.update(status: "ignored", resolved_at: Time.current)
      redirect_to admin_missing_path, notice: "تم تجاهل الباركود #{row.code}"
    end

    # GET /admin/next_code -> the next internal EAN-13 for this store, for an item the
    # shop packs or makes itself.
    def next_code
      code = InternalCode.next_for(current_store)
      render json: { code: code, label_url: admin_label_path(code) }
    end

    # GET /admin/label/:code -> printable EAN-13 label for that code.
    def label
      code = normalize(params[:code])
      return head :unprocessable_entity unless code.match?(/\A\d{13}\z/)
      send_data InternalCode.svg(code), type: "image/svg+xml", disposition: "inline"
    end

    private

    # Same normalisation the API and the sell screen use: 12 digits become 13 with a
    # leading zero, whitespace from a keyboard or a USB scanner is dropped.
    def normalize(raw)
      code = raw.to_s.gsub(/\s/, "")
      code = "0#{code}" if code.match?(/\A\d{12}\z/)
      code
    end
  end
end
