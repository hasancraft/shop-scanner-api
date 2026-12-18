# Catalogue spec: products, variants, barcodes, and the shelf scan

Internal design note, written 2026-12-18 from the owner's voice notes. It covers the
catalogue side of the shop app only: how a product and its variants are stored, what a
worker does with a phone at a shelf, what a customer sees when a barcode is not in the
catalogue, and how the shop finds out what is missing. Storefront, cart and checkout are
out of scope (section 10).

Nothing here is client-facing copy. Section 2 separates what the owner decided from what
is still open (section 9).

---

## 1. Where this lives today

- Front end: `shop-scanner-app` (static, Arabic, camera scan with zxing-wasm).
- Backend: this repo, Rails 8. `products`, `barcodes`, `sales`, `sale_items`,
  `admin_users`. Read-only JSON API under `/api` and `/api/v2`; everything editable sits
  under `/admin` behind a login. Two stores exist in one database: `alaila` (the shop) and
  `demo` (the portfolio item), selected by the API version and by the admin session.

Much of the model the owner described already exists. The gaps are currency and price
dates, the scan-first admin flow, add-variation mode, and the missing-barcode queue.

---

## 2. Decided by the owner

These came from him directly and are not open for redesign here.

1. **One product, many variants.** Variants share the product name and differ only by
   spec. There are no separate names per variant.
2. **One barcode per variant.** A barcode always identifies exactly one variant.
3. **Each variant carries a pack description and its own price.** Pack description is
   what the thing physically is: a piece, a box, a box of pieces.
4. **The worker scans at the shelf, one item at a time.** A known barcode opens that
   product's admin page with its variants listed as editable rows. An unknown barcode
   opens an empty product page with the scanned code filled in and the rest blank, ready
   to type. He can add as many variants as the product actually has.
5. **After a new product is created the page stays in add-variation mode**, so the next
   sibling barcode appends to the same product instead of starting a second one. Without
   this, every scan creates a separate product and there is no way to regroup them.
6. **A customer scanning an unknown barcode gets a plain answer**, not an error, and
   nothing suggests they did something wrong.
7. **That customer scan becomes a queue entry on the admin side**, so the shop learns
   what is missing from its own traffic instead of a manual audit.
8. **The queue holds one row per barcode, not per scan**, with a count and a last-seen
   date, so the owner can sort by demand. The row clears itself when the barcode is
   finally entered.
9. **Prices carry a currency and the date they were last set**, so a stale price is
   visible rather than silently wrong.
10. **Two staff scanning the same unknown barcode at the same moment**: the second lands
    on the product the first created, not a second empty page.

---

## 3. Data model

### 3.1 Product

The thing on the shelf, one row per product per store.

| field | type | notes |
|---|---|---|
| `id` | integer | |
| `name` | string(120) | shared by every variant. Required. |
| `category` | string | Arabic category label, as today. |
| `price` | decimal(10,2) | default price for the product when a variant has none. |
| `price_set_at` | datetime | **new.** when `price` was last changed. |
| `stock` | integer | per product, see open question 5. |
| `store` | string | `alaila` / `demo`. |

### 3.2 Variant

A variant is the existing `barcodes` row. It is not a new table: it already has one code,
its own price, a `label` (the pack description) and `units`. The spec fixes the meaning of
those fields rather than adding a parallel model.

| field | type | notes |
|---|---|---|
| `id` | integer | |
| `product_id` | integer | required, `on delete cascade` |
| `code` | string | unique across the whole table. 6 to 14 digits, EAN-13 stored as 13 digits with the leading zero. |
| `label` | string | **pack description**, free text: `قطعة`, `علبة`, `علبة 6 قطع`. Shown next to the price so the worker can tell variants apart. |
| `units` | integer | how many sellable pieces the pack holds. Default 1. |
| `price` | decimal(10,2) | price when sold under this barcode. Falls back to `product.price` when null. |
| `price_set_at` | datetime | **new.** when this variant's price was last changed. |

Rules:

- `code` unique globally, not per product and not per store. A barcode belongs to one
  variant of one product; the same physical product in two stores is two catalogue rows
  and two barcode rows, which is what the `store` column on products already implies.
- A variant is never renamed by typing a new name; it is re-specified by changing `label`,
  `units` or `price`.
- Deleting a product deletes its variants. Deleting a variant never deletes the product.

### 3.3 Currency

Decided: a price always has a currency and a set date. Open: whether currency lives on the
store or on each price (question 1). Recommended shape, one currency per store:

```
stores (new, or a config value per store)
  code          string   "alaila", "demo"
  currency      string   "EGP"
  currency_minor_units integer  2
```

If the answer is per price, add `currency` to `products` and `barcodes` instead and show
it beside every amount. Either way the front end formats `amount + currency`, and a price
whose `price_set_at` is older than the warning threshold is flagged in the admin list
(question 6).

### 3.4 Missing barcodes (the queue)

One row per `(store, code)`.

| field | type | notes |
|---|---|---|
| `id` | integer | |
| `store` | string | which shop's catalogue was missing it. |
| `code` | string | the scanned code, normalised the same way as `barcodes.code`. |
| `scan_count` | integer | default 1, incremented on repeat scans. |
| `first_seen_at` | datetime | |
| `last_seen_at` | datetime | indexed, sorted descending with `scan_count`. |
| `status` | string | `open`, `entered`, `ignored`. |
| `resolved_barcode_id` | integer | nullable, set when entered. |
| `resolved_at` | datetime | nullable. |

Unique index on `(store, code)`. The row is never deleted by the shop's normal use; it
moves to `entered` so the history of what people asked for survives.

---

## 4. Admin flow: the worker at the shelf

The admin side is Arabic, logged in, and used on a phone. Everything below assumes a
phone in one hand and the other hand on the shelf.

### 4.1 Routes

| route | purpose | status |
|---|---|---|
| `GET /admin/scan` | scan screen: camera, or type the code, or a USB/Bluetooth scanner typing into the field | **new** |
| `GET /admin/scan/:code` | resolve one code | **new** |
| `GET /admin/products/:id/edit?add_variation=1` | product page with the next scan appending to it | **new param on an existing page** |
| `POST /admin/products` | create product plus its first variant | exists, extended |
| `POST /admin/products/:id/barcodes` | append a variant | exists |
| `PATCH /admin/products/:id` | edit name, category, and the variant rows | exists |
| `GET /admin/missing` | the queue, sorted by demand | **new** |

### 4.2 The scan loop

```
        scan screen
             |
      code resolved
        /          \
   known          unknown
     |               |
product page    empty product page, code filled,
with variants   name and fields blank
     |               |
edit rows       type name, pack, price -> save
     |               |
   done          add-variation mode
                     |
              next sibling scan appends
                     |
              exit when the shelf is done
```

- One screen, one input. Scanning is the default action, typing is the fallback (camera
  unavailable, damaged label, or a barcode the camera cannot read).
- The scan screen keeps working after each resolve: the worker scans, fills, and scans
  again without navigating back by hand.
- A USB or Bluetooth scanner behaves as a keyboard: it types the digits and sends Enter
  into the focused field. Nothing extra is needed for it beyond keeping the field focused.

### 4.3 Known barcode

Resolve `code` against `barcodes` for the current store.

- Hit: go to that product's page. Header shows the product name and category. Below it,
  one row per variant: pack description, barcode, price, currency, price set date, stock
  handling as in question 5. Every row is editable in place and a row can be removed.
- The scanned variant is highlighted in the list, so the worker sees which one he just
  touched.
- The product name field is the only name in the form. Variants have no name field.

### 4.4 Unknown barcode

- No hit: open the product form with `barcodes[0][code]` filled in and nothing else.
  Cursor in the name field. Pack description defaults to `قطعة` with `units = 1` so the
  common case is one tap away.
- Saving creates the product and its first variant in one transaction.

### 4.5 Add-variation mode

- After a successful create from the scan flow, the page redirects to that product's edit
  page with `add_variation=1` rather than back to the product list.
- In that mode the page shows a "scan the next barcode" field, focused, and a note saying
  the next scan will be added to this product. Scanning a code posts it straight to
  `POST /admin/products/:id/barcodes` and the row appears in the list.
- If the next code is already known and belongs to a different product, the mode stops and
  offers to open that product instead. It must never steal a barcode.
- If the next code is already a variant of the same product, the page says so and does not
  duplicate the row.
- The mode ends when the worker presses "done" or leaves the page. Leaving with unsaved
  name or price edits warns first.
- The same field is available on any product page, not only right after creation: a
  product can gain variants months later.

### 4.6 Two workers, one unknown barcode

Both scan the same new code within seconds and both get an empty page. The unique index on
`barcodes.code` decides it:

- The first save wins.
- The second save raises a uniqueness conflict. The controller rescues it, finds the
  variant that now holds the code, and redirects to that product's page with a notice that
  someone else just entered it. The worker keeps the name he typed as a suggestion in a
  flash message rather than losing it silently.
- No second product is created and no barcode is reassigned.

### 4.7 Stale prices

- Every price write sets `price_set_at` to now, on both products and variants.
- The product list and the variant rows show the date. A price older than the threshold
  (question 6) gets a quiet marker, not a red error.
- The import path (`CatalogImport`) sets `price_set_at` on any row whose price it changes.

---

## 5. Customer side

### 5.1 Known barcode

`GET /api/v2/barcodes/:code` already returns the product with its variants
(`code`, `price`, `label`, `units`). The storefront shows the product page, highlights the
variant that was scanned, and lists the other pack sizes with their prices.

### 5.2 Unknown barcode

Nothing breaks and nothing reads as a failure. Current copy in the app says the barcode is
not registered and that products are added from the admin panel, which tells the customer
about internal tooling. Replace with a plain answer, for example:

> الباركود ده مش في قائمة المتجر لسه.

Under it, one line that keeps the shop useful: the customer can search by name, and the
shop has been told the item is missing. No exclamation, no red, no "خطأ".

### 5.3 Recording the miss

The customer's scan is what fills the queue. Who is allowed to write that record is open
(question 2). The two workable shapes:

- **A. Public write endpoint.** `POST /api/v2/barcodes/:code/misses` with the store
  implied by the version. Cheap and it captures real traffic, but it is an unauthenticated
  write, so it needs per-code aggregation (the queue is already one row per code),
  a per-IP throttle, and it should ignore requests that do not come from the app's own
  origin.
- **B. Admin-only.** The miss is recorded only when the shop's own phone scans it. No spam
  surface, but it only learns what staff happen to scan.

Recommended: A with the throttle, because the whole point is learning from customer
traffic, and the queue's one-row-per-code shape already limits the damage of repeated
scans.

---

## 6. The missing-barcode queue

### 6.1 Rules

- One row per `(store, code)`. A repeat scan increments `scan_count` and moves
  `last_seen_at`.
- The admin list sorts by `scan_count` descending, then `last_seen_at` descending. The
  barcode twenty people looked for this week is at the top, and the row says so in plain
  words.
- Each row shows the code, the count, the last-seen date, and the first-seen date.
- Entering the barcode through the normal product flow resolves every open row with that
  code: `status = entered`, `resolved_barcode_id`, `resolved_at`. The row leaves the open
  list by itself; nobody clears it by hand.
- A super user can mark a row `ignored` (discontinued item, damaged label, a code the shop
  will never stock). Ignored rows stay out of the open list and keep their history.
- The queue never creates products on its own. It is a list of what to enter next.

### 6.2 Screen

`GET /admin/missing`, one table, tap a row to go straight into the product form with that
code prefilled, which is the same state as an unknown scan (section 4.4). That makes
"enter what customers asked for" a single tap per row.

---

## 7. Seeding the catalogue

The first fill does not have to be typed by hand.

### 7.1 Open Food Facts

- Whole database published nightly as a tab-separated file, about 900 MB compressed.
  Columns include barcode, product name, brand, category, quantity, image URL. Open
  licence, credit required.
- Verified 2026-12-18: 4,973,339 products in total, of which **4,940 are tagged Egypt**.
  One tenth of one percent. Enough to make a first catalogue look populated, nowhere near
  a real Egyptian shop's range.
- Egyptian barcodes start with **622**. Filtering the full file by that prefix catches
  products nobody tagged with a country, so the real Egyptian count is higher than 4,940
  and can only be measured by downloading the file.
- Use: a one-off rake task (`rake catalogue:seed_off`, run manually, not on boot) that
  reads the file, keeps rows whose code starts with 622 or whose country is Egypt, and
  creates products with a single variant each. Re-runs must be idempotent on `code`.

### 7.2 Mapping

| Open Food Facts | here |
|---|---|
| `code` | `barcodes.code` |
| `product_name` | `products.name` |
| `categories` (first tag) | `products.category` |
| `quantity` | `barcodes.label` |
| no price | `barcodes.price` null, falls back to `products.price` |
| `image_url` | not stored yet (no image column in this schema) |

A seeded row is a starting point, not a finished product: the price, pack description and
stock are the shop's own facts and get filled on the shelf.

### 7.3 UPCitemdb

100 lookups a day, no key, no signup. It is a fallback for a single barcode the shop is
holding in its hand, not a bulk source. If it is wired at all, it belongs on the unknown
product page as a "look this code up" button that fills name and brand, and never as a
seeding path.

### 7.4 The gap that stays

Open Food Facts will not cover a real Egyptian shop's full range, and the honest bulk
source is the shop's own wholesaler price list, which already carries barcodes and prices.
The catalogue is expected to be seeded thin and filled from the queue and from shelf
scans.

---

## 8. API changes

Read-only stays read-only.

| method | path | change |
|---|---|---|
| `GET` | `/api/v2/barcodes/:code` | unchanged; returns `not_found` today, keeps doing so |
| `POST` | `/api/v2/barcodes/:code/misses` | **new**, if question 2 lands on A. Throttled, idempotent per code. |
| `GET` | `/admin/scan`, `/admin/scan/:code` | **new**, login required |
| `GET` | `/admin/missing` | **new**, login required |
| `POST` | `/admin/missing/:id/ignore` | **new**, super user only |

Response shape for the miss endpoint: `{ "code": "622...", "count": 3, "recorded": true }`.
A code that is actually in the catalogue returns `recorded: false` and does not create a
row, so a race between the front end's lookup and the miss call cannot pollute the queue.

---

## 9. Open questions

1. **Currency**: one currency per store (`EGP`), or a currency on each price? Recommended:
   per store, shown beside every amount.
2. **Who may record a customer miss**: public throttled endpoint (A), or admin-only (B)?
   Recommended: A.
3. **Is the queue per store?** Assumed yes, matching `products.store`. Confirm, because
   the portfolio store and the shop share one database.
4. **Scanning input in the admin**: camera, typed code, USB/Bluetooth scanner, or all
   three? Recommended: all three, with the scanner as a plain focused field.
5. **Is stock per product or per variant?** Today it is per product. A box of six and a
   single piece may not share a stock count.
6. **Stale-price threshold**: how old is too old before the admin flags a price? 30 days,
   90, or no flag at all.
7. **Keep `products.price` at all?** It exists as the fallback for a variant with no
   price. If every variant always has a price, it can go; if it stays, the admin form has
   to explain what it is for.
8. **Images**: the schema has no image column, so a scanned product shows a category icon.
   Do we want one photo per product, and if so, stored where?

---

## 10. Out of scope here

Storefront layout, search ranking, cart, checkout, delivery, the sell screen and receipts,
sales reporting, admin user management, and the import file format. Those exist and are
unchanged by this spec, except that `CatalogImport` gains `price_set_at` (section 4.7).
