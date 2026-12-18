module Admin
  class SalesController < BaseController
    def index
      scope = Sale.where(store: current_store).includes(:admin_user, :sale_items).order(id: :desc)
      scope = scope.where(admin_user_id: current_admin.id) unless current_admin.super?
      @sales = scope.limit(100)
      @today_total = scope.where(created_at: Time.zone.now.beginning_of_day..).sum(:total)
    end

    def show
      @sale = Sale.where(store: current_store).find(params[:id])
      head :forbidden if !current_admin.super? && @sale.admin_user_id != current_admin.id
    end

    # JSON: { items: [{product_id, barcode_id, qty}], paid: 100 }. Prices always come from the database.
    def create
      items = Array(params[:items]).map { |i| i.respond_to?(:permit) ? i.permit(:product_id, :barcode_id, :qty).to_h : {} }
      return render(json: { error: "empty" }, status: :unprocessable_entity) if items.empty?
      sale = Sale.new(admin_user: current_admin, store: current_store)
      Sale.transaction do
        items.each do |i|
          p = Product.in_store(current_store).find(i["product_id"])
          b = i["barcode_id"].to_i > 0 ? p.barcodes.find(i["barcode_id"]) : nil
          qty = [[i["qty"].to_i, 1].max, 9999].min
          sale.sale_items.build(product: p, barcode: b, name: p.name, label: b&.label, code: b&.code, qty: qty,
                                units: b&.units || 1, unit_price: b ? b.sell_price : p.price)
          # Stock is counted per variant, so a sale comes off the variant it was sold as.
          b&.update_columns(stock: [b.stock.to_i - qty * (b.units || 1), 0].max)
        end
        sale.total = sale.sale_items.sum { |si| si.unit_price * si.qty }
        sale.paid = params[:paid].presence&.to_d
        sale.save!
      end
      render json: { id: sale.id, total: sale.total.to_f, paid: sale.paid&.to_f, change: sale.paid ? (sale.paid - sale.total).to_f : nil }
    rescue ActiveRecord::RecordNotFound
      render json: { error: "bad_item" }, status: :unprocessable_entity
    end
  end
end
