Rails.application.routes.draw do
  get "up" => "rails/health#show"

  # Public, read-only JSON API. v1 = portfolio demo store, v2 = customer store.
  scope "/api", defaults: { format: :json } do
    get "v2/products", to: "api/products#index", defaults: { v: "2" }
    get "v2/products/:id", to: "api/products#show", defaults: { v: "2" }
    get "v2/barcodes/:code", to: "api/products#by_barcode", defaults: { v: "2" }
    # Public, throttled: the customer app reports a code the catalogue does not have.
    post "v2/barcodes/:code/misses", to: "api/products#record_miss", defaults: { v: "2" }
    get "products", to: "api/products#index"
    get "products/:id", to: "api/products#show"
    get "barcodes/:code", to: "api/products#by_barcode"
  end

  # Login-protected dashboard (the only place anything is editable)
  namespace :admin do
    root to: redirect("/admin/products")
    get "login", to: "sessions#new"
    post "login", to: "sessions#create"
    delete "logout", to: "sessions#destroy"
    post "store", to: "sessions#store"
    resources :products, except: :show do
      resources :barcodes, only: %i[create destroy]
    end
    resources :barcodes, only: :create, as: :new_barcode
    # The shelf flow: scan a code, land on its product, and the queue of what is missing.
    get "scan", to: "scans#show"
    get "scan/:code", to: "scans#resolve", as: :scan_code
    get "next_code", to: "scans#next_code"
    get "label/:code", to: "scans#label", as: :label
    get "missing", to: "scans#queue", as: :missing
    post "missing/:id/ignore", to: "scans#ignore", as: :ignore_missing
    get "sell", to: "sell#show"
    get "sell/lookup", to: "sell#lookup"
    get "sell/search", to: "sell#search"
    resources :sales, only: %i[index show create]
    get "import", to: "imports#new"
    post "import", to: "imports#create"
    get "import/template", to: "imports#template"
    resources :users, except: :show
  end

  root to: proc { [200, { "content-type" => "application/json" }, ['{"name":"alaila-api","status":"ok"}']] }
end
