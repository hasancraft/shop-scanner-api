class Product < ApplicationRecord
  STORES = %w[alaila demo].freeze
  STALE_PRICE_DAYS = 90

  has_many :barcodes, dependent: :destroy
  has_many :sale_items, dependent: :nullify
  accepts_nested_attributes_for :barcodes, allow_destroy: true,
    reject_if: ->(a) { a[:code].blank? && a[:id].blank? }

  has_one_attached :photo

  validates :name, presence: true, length: { maximum: 120 }
  validates :category, presence: true
  validates :store, inclusion: { in: STORES }
  validates :price, numericality: { greater_than_or_equal_to: 0 }

  before_save :stamp_price_set_at

  scope :in_store, ->(s) { where(store: s) }
  scope :search, ->(q) {
    next all if q.blank?
    like = "%#{sanitize_sql_like(q.strip.downcase)}%"
    left_joins(:barcodes).where("LOWER(products.name) LIKE :l OR barcodes.code LIKE :l", l: like).distinct
  }

  # Stock lives on the variant rows (CATALOGUE-SPEC 3.2); the product's number is their
  # sum, which is what the storefront says is available.
  def stock
    return barcodes.sum { |b| b.stock.to_i } if barcodes.loaded?
    barcodes.sum(:stock)
  end

  # A price with no set date reads as unset rather than as zero.
  def price_set? = price_set_at.present?
  def stale_price? = price_set? && price_set_at < STALE_PRICE_DAYS.days.ago

  # v1 (portfolio demo): unchanged shape.
  def as_api
    { id: id, name: name, cat: category, price: price.to_f, stock: stock, barcodes: barcodes.map(&:code) }
  end

  # v2 (customer app): barcodes with their own price, label and stock.
  def as_api_v2
    { id: id, name: name, cat: category, price: price.to_f, stock: stock,
      barcodes: barcodes.map { |b| { code: b.code, price: b.sell_price.to_f, label: b.label, units: b.units, stock: b.stock.to_i } } }
  end

  private

  def stamp_price_set_at
    self.price_set_at = Time.current if will_save_change_to_price? && price.present? && price.to_d.positive?
  end
end
