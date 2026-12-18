# Indexes the paged catalogue list and its category filter use.
class CatalogueListIndexes < ActiveRecord::Migration[8.1]
  def change
    add_index :products, %i[store id]
    add_index :products, %i[store category]
  end
end
