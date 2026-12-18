module Admin
  class BarcodesController < BaseController
    before_action :require_super

    def create
      product = Product.in_store(current_store).find(params[:product_id] || params.dig(:barcode, :product_id))
      bc = product.barcodes.build(barcode_params)
      if bc.save
        MissingBarcode.resolve!(store: current_store, code: bc.code, barcode: bc)
        if params[:add_variation].present?
          redirect_to edit_admin_product_path(product, add_variation: 1, variant: bc.id),
            notice: "تمت إضافة #{bc.code}. امسح الباركود التالي، أو اضغط \"تم\"."
        else
          redirect_to admin_products_path, notice: "تم ربط الباركود #{bc.code} بالمنتج: #{product.name}"
        end
      else
        collision(bc, product)
      end
    end

    def destroy
      bc = Barcode.joins(:product).where(products: { store: current_store }).find_by!(id: params[:id], product_id: params[:product_id])
      bc.destroy
      redirect_to admin_products_path, notice: "تم حذف الباركود #{bc.code}"
    end

    private

    def barcode_params
      params.require(:barcode).permit(:code, :price, :label, :units, :stock).tap { |h| h[:price] = nil if h[:price].blank? }
    end

    # A barcode already belongs to one variant of one product. It is never stolen: the
    # worker is sent to the product that holds it, or told it is already on this one.
    def collision(bc, product)
      existing = bc.errors[:code].any? ? Barcode.find_by(code: bc.code) : nil
      if existing && existing.product_id == product.id
        redirect_to edit_admin_product_path(product, add_variation: 1),
          alert: "الباركود #{bc.code} موجود بالفعل في هذا المنتج."
      elsif existing
        redirect_to edit_admin_product_path(existing.product_id),
          alert: "الباركود #{bc.code} مسجل لمنتج آخر: #{existing.product.name}. تم فتحه بدلاً من سرقته."
      else
        redirect_to edit_admin_product_path(product, add_variation: 1),
          alert: "تعذر الحفظ: #{bc.errors.full_messages.join(' ')}"
      end
    end
  end
end
