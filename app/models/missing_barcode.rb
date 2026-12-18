# The queue of codes the customer app reported as missing from a store's catalogue
# (CATALOGUE-SPEC 3.4 and 6). One row per (store, code); repeats bump the count.
class MissingBarcode < ApplicationRecord
  STATUSES = %w[open entered ignored].freeze

  has_one_attached :image

  validates :store, inclusion: { in: Product::STORES }
  validates :code, presence: true, format: { with: /\A\d{6,14}\z/ }
  validates :status, inclusion: { in: STATUSES }

  scope :in_store, ->(s) { where(store: s) }
  scope :open_rows, -> { where(status: "open") }
  scope :by_demand, -> { order(scan_count: :desc, last_seen_at: :desc) }

  # Records one miss. Repeats of a code inside the window update the row instead of
  # adding a second one, and a frame that cannot be stored never loses the miss.
  def self.record!(store:, code:, image: nil)
    row = find_or_initialize_by(store: store.to_s, code: code.to_s)
    row.scan_count = row.persisted? ? row.scan_count + 1 : 1
    row.first_seen_at ||= Time.current
    row.last_seen_at = Time.current
    row.status = "open" if row.status.blank?
    row.save!
    if image
      begin
        row.image.attach(image)
      rescue StandardError => e
        Rails.logger.warn("miss frame not stored: #{e.class} #{e.message}")
      end
    end
    row
  end

  # Entering the barcode through the normal product flow resolves every open row with
  # that code, and drops the frame it was holding.
  def self.resolve!(store:, code:, barcode: nil)
    in_store(store.to_s).where(code: code.to_s).where.not(status: "entered").find_each do |row|
      row.image.purge if row.image.attached?
      row.update_columns(status: "entered", resolved_barcode_id: barcode&.id,
        resolved_at: Time.current, updated_at: Time.current)
    end
  end

  def demand_label
    case scan_count.to_i
    when 0, 1 then "مرة واحدة"
    when 2 then "مرتان"
    when 3..10 then "#{scan_count} مرات"
    else "#{scan_count} مرة"
    end
  end
end
