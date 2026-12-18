# One row per store, holding the last internal code number issued to it.
class StoreCounter < ApplicationRecord
  validates :store, presence: true, uniqueness: true
  validates :internal_code, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
end
