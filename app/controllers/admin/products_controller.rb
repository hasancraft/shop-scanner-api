module Admin
  class ProductsController < BaseController
    before_action :require_super, except: :index
    before_action :set_product, only: %i[edit update destroy]

    PER_PAGE = 50

    def index
      scope = Product.in_store(current_store).search(params[:q])
      @total = scope.count
      @page = [params[:page].to_i, 1].max
      @pages = [(@total.to_f / PER_PAGE).ceil, 1].max
      @page = @pages if @page > @pages
      @products = scope.select(:id, :name, :category, :price, :price_set_at, :store)
        .includes(:barcodes).order(:id).limit(PER_PAGE).offset((@page - 1) * PER_PAGE)
      @missing_count = MissingBarcode.in_store(current_store).open_rows.count
    end

    def new
      @product = Product.new(category: "عام", store: current_store)
      @product.barcodes.build(units: 1, label: "قطعة", code: params[:code])
    end

    def create
      @product = Product.new(product_params.merge(store: current_store))
      if @product.save
        resolve_queue
        if from_scan?
          redirect_to edit_admin_product_path(@product, add_variation: 1),
            notice: "تمت الإضافة. امسح الباركود التالي لإضافته إلى نفس المنتج، أو اضغط \"تم\"."
        else
          redirect_to admin_products_path, notice: "تمت الإضافة"
        end
      elsif (taken = taken_code)
        redirect_to edit_admin_product_path(taken.product_id),
          alert: "الباركود #{taken.code} أُدخل للتو من شخص آخر، وهذه صفحة منتجه: #{taken.product.name}"
      else
        render :new, status: :unprocessable_entity
      end
    end

    def edit
      @product.barcodes.build(units: 1, label: "قطعة") if @product.barcodes.empty?
      @missing_count = MissingBarcode.in_store(current_store).open_rows.count
    end

    def update
      if @product.update(product_params)
        resolve_queue
        redirect_to edit_admin_product_path(@product), notice: "تم الحفظ"
      else
        render :edit, status: :unprocessable_entity
      end
    end

    def destroy
      @product.destroy
      redirect_to admin_products_path, notice: "تم الحذف"
    end

    private

    def set_product = @product = Product.in_store(current_store).find(params[:id])

    def from_scan? = params[:from_scan].present? || params[:add_variation].present?

    def product_params
      params.require(:product).permit(:name, :category, :price,
        barcodes_attributes: %i[id code price label units stock _destroy])
    end

    # Every code that ends up on this product leaves the missing queue by itself.
    def resolve_queue
      @product.barcodes.reload.each do |b|
        MissingBarcode.resolve!(store: current_store, code: b.code, barcode: b)
      end
    end

    # Two workers saving the same new barcode at once: the unique index lets the first
    # through, and the second lands on the product that now holds the code.
    def taken_code
      @product.barcodes.each do |b|
        next if b.errors[:code].blank?
        found = Barcode.find_by(code: b.code)
        return found if found
      end
      nil
    end
  end
    end
