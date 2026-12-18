# Catalogue spec: products, variants, barcodes, and the shelf scan

Internal design note, written 2026-12-18 from the owner's voice notes. It covers the
catalogue side of the shop app only: how a product and its variants are stored, what a
worker does with a phone at a shelf, what a customer sees when a barcode is not in the
catalogue, and how the shop finds out what is missing. Storefront, cart and checkout are
out of scope (section 10).

Nothing here is client-facing copy. Section 2 lists what the owner decided; nothing is
still open (section 9).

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
11. **Stock is counted per variant, not per product.** His words: the stock count varies.
    A box of six and a single piece are counted separately.
12. **The customer app tells the backend when a barcode is missing**, while the customer
    still sees an ordinary message. The endpoint is public, throttled per device and per
    IP, so one phone cannot flood it.
13. **The admin queue shows an image with each barcode that needs attending.** The
    customer app captures a frame of the item while the camera is already open for the
    barcode, and that frame travels with the miss.
14. **One currency per store: EGP.** Every price is in it.
15. **The missing-barcode queue is per store.**
16. **Admin scanning accepts all three inputs**: the camera, a typed code, and a USB or
    Bluetooth scanner.
17. **A stale price is flagged at 90 days.**
18. **`products.price` stays** as the fallback for a variant that has no price of its own.
19. **A captured frame is deleted as soon as the barcode is entered**, and a frame still
    unattached after 90 days is dropped.
20. **One optional photo per product**, stored in the same bucket as the miss frames,
    private, served through signed URLs.
21. **A product that already carries a real barcode is scanned, never generated.** Items
    the shop makes or packs itself get a generated internal EAN-13 from the 20 to 29 range,
    in a fixed block per store, taken from a counter, with a computed check digit.

Items 14 to 20 were put to him as defaults in one message and he did not object to any of
them, so they are recorded as decided rather than proposed.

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
| `stock` | integer | **stops being the source of truth.** Availability on the storefront is the sum of the variant stocks (section 3.2). Keep the column as a counter cache or drop it; the admin form stops asking for it. |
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
| `stock` | integer | **new.** the count for this pack size, default 0. The shelf count lives here, not on the product. |

Rules:

- `code` unique globally, not per product and not per store. A barcode belongs to one
  variant of one product; the same physical product in two stores is two catalogue rows
  and two barcode rows, which is what the `store` column on products already implies.
- A variant is never renamed by typing a new name; it is re-specified by changing `label`,
  `units` or `price`.
- Deleting a product deletes its variants. Deleting a variant never deletes the product.
- Stock per variant: a box of six and a single piece are counted separately, which is what
  the shelf actually looks like. The product page shows the sum so the storefront can say
  "available" without adding up variants in the browser.
- Migration for the data that exists today: add `barcodes.stock` defaulting to 0, then move
  each product's current `stock` onto its variants. One variant takes the whole count;
  when there are several, the first by id takes it, so the totals the shop already sees do
  not change. Any product with no variant at all is listed in the migration report rather
  than silently losing its count.

### 3.3 Currency

Decided: a price always has a currency and a set date, and there is one currency per
store: `EGP`.

```
stores (new, or a config value per store)
  code          string   "alaila", "demo"
  currency      string   "EGP"
  currency_minor_units integer  2
```

The front end formats `amount + currency`, and the admin shows the code beside every price
field so nobody types a number into an ambiguous box. A price whose `price_set_at` is older
than 90 days is flagged in the admin list (section 4.7).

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
| `image` | attachment | the latest frame sent with the miss, one per row (section 6.3). |

Unique index on `(store, code)`. The queue is per store, settled: the portfolio store and
the shop keep separate lists in the shared database. The row is never deleted by the shop's
normal use; it moves to `entered` so the history of what people asked for survives.

### 3.5 Product photo

Decided: one optional photo per product.

| field | type | notes |
|---|---|---|
| `photo` | attachment | optional, one per product. |

- Stored in the same bucket as the miss frames (section 8.1), private, served to the admin
  and to the storefront through short-lived signed URLs.
- The storefront uses it on the product page in place of the category icon, and falls back
  to the icon when a product has none. The admin product form can set, replace or remove
  it.
- Seeding does not copy Open Food Facts images: they carry their own licence, and the
  product photo is the shop's own.

### 3.6 Codes for items created in the shop

The rule above all of this: **a product that already carries a real barcode is scanned,
never generated.** Generation exists only for what the shop makes or packs itself and that
has no barcode of its own.

- EAN-13 codes beginning with 2, the 20 to 29 prefix range, are reserved by GS1 for
  internal use and are never issued to a real product. A generated code therefore cannot
  clash with one the shop will later scan off a real pack.
- Allocation is deterministic, not random: a fixed block per store, then a counter, then a
  computed EAN-13 check digit, with the unique index on `barcodes.code` as the final guard.
- Shape: `20`, a three-digit store block (`001` for `alaila`, `002` for `demo`), a
  seven-digit counter starting at `0000001`, then the check digit over the first twelve
  digits. The first code `alaila` issues is `2000100000014`: `200010000001` with a check
  digit of 4.
- Each store gets its own block, so two stores can never allocate the same code even
  though they share one database.
- A skipped number is fine and is never reused. Reusing one would point an old printed
  label at a different product. A deleted product's internal code stays retired.
- The counter is a row per store, read and incremented inside the same transaction that
  saves the variant, so two workers generating at the same moment cannot get the same
  number. If the unique index still catches a collision, the save retries once with the
  next number and then fails loudly rather than guessing.

Two consequences, both accepted:

- The printed label is a normal EAN-13. Any scanner reads it, including the shop's own
  phone and the customer's app, so an in-store item behaves like any other product at the
  till and in the storefront.
- It is only meaningful inside that shop. Another shop scanning it gets nothing, and a
  code that has to travel between retailers needs a GS1 membership. For something packed
  in the back room, that is the correct trade.

Label printing: reuse the app's existing EAN-13 SVG renderer, printed no smaller than
37 x 26 mm with a quiet zone on both sides, which is what makes a cheap scanner read it
first time.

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

- One screen, one input. All three ways in are accepted: the camera, a typed code, and a
  USB or Bluetooth scanner. Scanning is the default action; typing is the fallback (camera
  unavailable, damaged label, or a barcode the camera cannot read).
- The scan screen keeps working after each resolve: the worker scans, fills, and scans
  again without navigating back by hand.
- A USB or Bluetooth scanner behaves as a keyboard: it types the digits and sends Enter
  into the focused field. Nothing extra is needed for it beyond keeping the field focused.

### 4.3 Known barcode

Resolve `code` against `barcodes` for the current store.

- Hit: go to that product's page. Header shows the product name and category. Below it,
  one row per variant: pack description, barcode, price, currency, price set date, and
  that variant's stock. Every row is editable in place and a row can be removed. The
  product header shows the sum of the variant counts and does not offer a stock field.
- The scanned variant is highlighted in the list, so the worker sees which one he just
  touched.
- The product name field is the only name in the form. Variants have no name field.

### 4.4 Unknown barcode

- No hit: open the product form with `barcodes[0][code]` filled in and nothing else.
  Cursor in the name field. Pack description defaults to `قطعة` with `units = 1` so the
  common case is one tap away.
- Saving creates the product and its first variant in one transaction. Stock is typed on
  the variant row; the product form has no stock field of its own.
- When the item has no barcode of its own (packed or made in the shop), the form offers
  "generate a code": it fills the field with the next internal code for the store and
  offers the label for printing (section 3.6). Scanning a real barcode always takes
  precedence; nothing generated ever overwrites a code that was scanned.

### 4.5 Add-variation mode

- After a successful create from the scan flow, the page redirects to that product's edit
  page with `add_variation=1` rather than back to the product list.
- In that mode the page shows a "scan the next barcode" field, focused, and a note saying
  the next scan will be added to this product. Scanning a code posts it straight to
  `POST /admin/products/:id/barcodes` and the row appears in the list. The appended row
  carries its own pack description, price and stock, so a sibling barcode becomes a
  complete variant in one step.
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
- The product list and the variant rows show the date. A price older than 90 days gets a
  quiet marker, not a red error.
- The import path (`CatalogImport`) sets `price_set_at` on any row whose price it changes.

---

## 5. Customer side

### 5.1 Known barcode

`GET /api/v2/barcodes/:code` already returns the product with its variants
(`code`, `price`, `label`, `units`). It gains each variant's `stock`, and the product's
`stock` becomes the sum of them. The storefront shows the product page, highlights the
variant that was scanned, and lists the other pack sizes with their prices and whether
that pack is in stock.

### 5.2 Unknown barcode

Nothing breaks and nothing reads as a failure. Current copy in the app says the barcode is
not registered and that products are added from the admin panel, which tells the customer
about internal tooling. Replace with a plain answer, for example:

> الباركود ده مش في قائمة المتجر لسه.

Under it, one line that keeps the shop useful: the customer can search by name, and the
shop has been told the item is missing. No exclamation, no red, no "خطأ".

### 5.3 Recording the miss

Settled: the customer app calls the backend when a barcode is missing, and the customer
still sees an ordinary message. `POST /api/v2/barcodes/:code/misses`, with the store
implied by the version.

- Throttled per device and per IP, so one phone cannot flood it: a device records at most
  10 distinct misses an hour and an IP at most 30. Repeats of the same code inside that
  window update the existing row's count instead of adding traffic.
- The throttle applies only to recording the miss, never to the scan itself. A customer who
  hits the limit still gets a normal scan and a normal answer; the only thing that does not
  happen is the queue row. Under heavy traffic the queue under-reports rather than the app
  failing, which is the correct trade. A throttled call is answered `200` with
  `recorded: false, throttled: true`, never with an error the app might surface.
- Requests that do not come from the app's own origin are ignored.
- A miss for a code that is in the catalogue records nothing and answers
  `recorded: false`, so a race between the lookup and the miss call cannot pollute the
  queue.
- The frame captured with the miss rides along in the same request (section 6.3). A miss
  with no frame, or with a frame that fails to upload, is still recorded.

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
- Each row carries the frame the customer's app sent with the miss (section 6.3), so the
  owner can see the item instead of guessing from a number. A newer frame for the same
  code replaces the older one; a row keeps one image, not a history of them.
- The queue never creates products on its own. It is a list of what to enter next.

### 6.2 Screen

`GET /admin/missing`, one table, sorted by demand. Each row shows a thumbnail of the
captured frame big enough to recognise the pack, the code, the count, and the first-seen
and last-seen dates. Tapping a row opens the product form with that code prefilled and the
frame beside it, so the worker can match the item in his hand. That is the same state as
an unknown scan (section 4.4), which makes "enter what customers asked for" a single tap
per row.

### 6.3 The frame that travels with a miss

Decided: the queue shows an image, and the customer's app supplies it from the camera that
is already open. Retention is settled too (section 8.1). The mechanics below are the
proposal, not his call.

- Capture after the decode, not before: a frame is taken only once a code is known to be
  missing, so a normal successful scan never sends a photo.
- Downscale on the device before upload, 800 px on the long edge, JPEG around quality 70.
  That lands near 40 to 60 KB instead of a 3 MB camera frame, so the customer pays almost
  nothing for it.
- One request, `multipart/form-data`, the code in the path and the frame in an `image`
  part. No second round trip, no orphan uploads.
- The server keeps it as a Rails Active Storage attachment on the `missing_barcodes` row.
  One image per row, replaced by a newer scan.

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
| `image_url` | left empty: the product photo is the shop's own, and these images carry their own licence |

A seeded row is a starting point, not a finished product: the price, pack description and
stock are the shop's own facts and get filled on the shelf, and the stock is typed on the
variant, not the product (section 3.2).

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
| `POST` | `/api/v2/barcodes/:code/misses` | **new**, settled. Public, throttled per device and per IP, idempotent per code, optional `image` part. |
| `GET` | `/admin/scan`, `/admin/scan/:code` | **new**, login required |
| `GET` | `/admin/missing` | **new**, login required |
| `POST` | `/admin/missing/:id/ignore` | **new**, super user only |

Response shape for the miss endpoint: `{ "code": "622...", "count": 3, "recorded": true }`.
A code that is actually in the catalogue returns `recorded: false` and does not create a
row. A request whose image is too large or not a JPEG is answered `image_rejected: true`
and the miss is still recorded without it. A throttled request answers
`recorded: false, throttled: true` with status 200, so the app never treats the limit as a
failure and the customer's scan is unaffected.

### 8.1 Where the frames are stored

- Render's disk is ephemeral, so not there. An S3-compatible bucket, with Cloudflare R2 as
  the free option that fits: 10 GB and no egress charge. Active Storage's S3 service points
  at it. Supabase Storage works the same way if the shop already has a project.
- Storage grows with distinct missing codes, not with scans, because a row holds one
  frame: 100,000 missing codes at 50 KB is about 5 GB, which is the free tier.
- The bucket stays private. The admin page gets short-lived signed URLs from Active
  Storage, so an image link cannot be passed around.
- Product photos live in the same bucket, under their own prefix, with the same private
  setting and signed URLs.
- Retention is settled: a miss frame is deleted as soon as the barcode is entered, and a
  frame still unattached after 90 days is dropped, so the bucket only ever holds current
  demand. Product photos stay until the product is deleted or the photo is replaced.
- Privacy: the frame is a photo of a shelf taken by a customer and may catch hands or
  people. Keeping one downscaled frame per missing code limits it, and capturing only
  after a miss is decoded keeps normal scans photo-free. Whether the shop discloses the
  capture in its own terms is the shop's call, not something this app decides.

---

## 9. Open questions

None. Everything raised while writing this was settled: the twenty-one decisions in
section 2, fourteen of them from him directly and the last seven put to him as defaults in
one message and accepted without objection. Anything new that comes up while building it belongs
here.

---

## 10. Out of scope here

Storefront layout, search ranking, cart, checkout, delivery, the sell screen and receipts,
sales reporting, admin user management, and the import file format. Those exist and are
unchanged by this spec, except two things. `CatalogImport` gains `price_set_at` (section
4.7), and it writes stock onto the variant row instead of the product: its file already
carries one row per barcode with a stock column, so per-variant stock fits the import
better than the current behaviour did.
