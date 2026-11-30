# MLK Sync Store — Phase 1 (Foundation) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A single-device, fully offline MLK Sync Store app (Windows + Android) with products, multi-tier sell prices, suppliers with per-supplier prices, cheapest-supplier recommendation on purchase, highest-cost-based sell suggestion, purchases, sales (cash / card / debt / mixed) with loss protection, last purchase/sale dates, Arabic + French UI, built and tested entirely by GitHub Actions.

**Architecture:** Flutter app. Pure-Dart domain layer (`lib/domain/`) holds all pricing rules and is unit-tested without Flutter. A local SQLite database via Drift (`lib/data/`) stores everything; stock is never stored as a number — it is the sum of `stock_movements` rows (operation log), which is what phase 2's sync will replicate. Services (`lib/services/`) combine domain rules and the database in single transactions. UI (`lib/ui/`) only calls services.

**Tech Stack:** Flutter stable (3.x, Dart 3), drift + drift_flutter + sqlite3_flutter_libs, build_runner + drift_dev, flutter_localizations + intl (ARB files), mobile_scanner (Android camera barcode), GitHub Actions (ubuntu for analyze/test/APK, windows for EXE).

**Spec:** `docs/superpowers/specs/2026-11-30-mlk-sync-store-design.md` (§7.1–7.4, §7.3 card payments, §7.11.2 branding, §8, §9 phase 1)

## Global Constraints

- Owner works **from a phone only**: no step may require running anything on the owner's PC. Flutter is not installed in the agent workspace either — every build/test runs in GitHub Actions; verification = a green workflow run.
- Free plans only; no paid service, no Firebase in phase 1.
- Repo `milouk18/mlk-sync-store` stays private; work on branch `feat/phase1-foundation`; never merge to `main` without the owner's explicit OK.
- Android applicationId: `com.mlk.syncstore` (release) and `com.mlk.syncstore.debug` (test build). Never change after first release.
- Release APK signing key comes only from GitHub Secrets `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`, added by the owner; if absent, the release job is skipped (not failed). No secret ever in the repo or the app.
- Languages: Arabic (default, RTL) and French (LTR), switchable per user. Currency DZD shown as `دج` (ar) / `DA` (fr).
- Money is stored as integer **centimes** (`int`), never `double`.
- Default sell tiers: `retail` (تجزئة / Détail), `semiWholesale` (نصف جملة / Demi-gros), `wholesale` (جملة / Gros).
- Payment methods: `cash`, `card` (CIB/Edahabia via TPE, optional reference), `debt`, `mixed`.

## Review Focus

1. **Product with no supplier price** — recommendation and suggested price must return "none" (null), the UI shows "—", nothing crashes. Test in Task 2.
2. **Two suppliers with the same lowest price** — recommend the one updated most recently, deterministically. Test in Task 2.
3. **Mixed payment whose parts don't add up to the total** — sale is rejected with a clear error, nothing is written. Test in Task 5.
4. **Selling more than the stock on hand** — sale is allowed (shops often sell before entering the purchase) but the line is flagged and stock goes negative visibly. Test in Task 5.
5. **Duplicate barcode across two products** — second save is rejected. Test in Task 3.

---

## File Structure

```
pubspec.yaml, analysis_options.yaml, l10n.yaml
.github/workflows/ci.yml            analyze + test + build APK (debug) + Windows
.github/workflows/release.yml       signed APK + Windows zip on tag v*
tool/bootstrap.sh                   flutter create for platform folders (CI)
lib/main.dart                       app entry, theme, locale
lib/domain/money.dart               centimes helpers
lib/domain/pricing.dart             SupplierPrice, recommendations, loss check
lib/domain/payment.dart             PaymentMethod, Payment, validation
lib/data/database.dart              Drift tables + AppDatabase
lib/services/catalog_service.dart   products, tiers, barcodes, supplier prices
lib/services/purchase_service.dart  purchase invoices
lib/services/sale_service.dart      sales, stock, last-sale date
lib/l10n/app_ar.arb, app_fr.arb
lib/ui/theme.dart, lib/ui/shell.dart
lib/ui/products/…, lib/ui/sales/…, lib/ui/purchases/…
test/domain/…, test/services/…, test/ui/…
```

---

### Task 1: Project skeleton + CI that builds Windows and Android

**Files:**
- Create: `pubspec.yaml`, `analysis_options.yaml`, `lib/main.dart`, `tool/bootstrap.sh`, `.github/workflows/ci.yml`, `test/smoke_test.dart`, `.gitignore`

**Interfaces:**
- Produces: `MlkSyncStoreApp` widget in `lib/main.dart`; CI job names `test`, `android`, `windows`.

- [ ] **Step 1:** Write `test/smoke_test.dart`: pump `MlkSyncStoreApp()` and `expect(find.text('MLK Sync Store'), findsOneWidget)`.
- [ ] **Step 2:** Create `pubspec.yaml` (name `mlk_sync_store`, sdk `>=3.4.0 <4.0.0`, deps listed in Tech Stack, `flutter: generate: true`), `analysis_options.yaml` (`flutter_lints`), minimal `lib/main.dart` (MaterialApp, title text `MLK Sync Store`).
- [ ] **Step 3:** `tool/bootstrap.sh`: if `android/` or `windows/` missing, run `flutter create --org com.mlk --project-name mlk_sync_store --platforms=android,windows .`, then set `applicationId "com.mlk.syncstore"` and a `debug { applicationIdSuffix ".debug" }` build type in `android/app/build.gradle*`. Commit the generated folders in this task so later runs are no-ops.
- [ ] **Step 4:** `ci.yml` on push/PR: job `test` (ubuntu, subosito/flutter-action stable, `bash tool/bootstrap.sh`, `flutter pub get`, `dart run build_runner build --delete-conflicting-outputs`, `flutter analyze`, `flutter test`); job `android` needs test (`flutter build apk --debug`, upload artifact `mlk-sync-store-debug-apk`); job `windows` needs test on `windows-latest` (`flutter build windows --release`, zip `build/windows/x64/runner/Release`, upload artifact `mlk-sync-store-windows`).
- [ ] **Step 5:** Commit, push branch `feat/phase1-foundation`.
- [ ] **Step 6:** Verify via `gh api repos/milouk18/mlk-sync-store/actions/runs?branch=feat/phase1-foundation` — Expected: latest run `conclusion: success`, both artifacts present.

### Task 2: Pricing rules (pure Dart)

**Files:**
- Create: `lib/domain/money.dart`, `lib/domain/pricing.dart`
- Test: `test/domain/pricing_test.dart`

**Interfaces:**
- Produces:
  - `class SupplierPrice { final String supplierId; final String supplierName; final int unitCostCentimes; final DateTime updatedAt; }`
  - `SupplierPrice? bestPurchaseOffer(List<SupplierPrice> prices)` — lowest cost; tie → latest `updatedAt`; empty → null.
  - `SupplierPrice? highestCost(List<SupplierPrice> prices)` — empty → null.
  - `int? suggestedSellPrice(List<SupplierPrice> prices, {required double marginPercent})` — `ceil(highestCost × (1 + margin/100))` rounded **up to the whole dinar** (multiple of 100 centimes); empty → null.
  - `bool isBelowCost({required int sellCentimes, required int costCentimes})`.
  - `String formatDzd(int centimes, String locale)` in `money.dart`.

- [ ] **Step 1: Failing tests** (spec example: حسام 130, خالد 150, أيوب 120):
```dart
final p = [sp('حسام', 13000, d1), sp('خالد', 15000, d2), sp('أيوب', 12000, d3)];
expect(bestPurchaseOffer(p)!.supplierName, 'أيوب');
expect(highestCost(p)!.unitCostCentimes, 15000);
expect(suggestedSellPrice(p, marginPercent: 20), 18000);
expect(bestPurchaseOffer([]), isNull);
expect(suggestedSellPrice([], marginPercent: 20), isNull);
// tie: same 12000, newer wins
expect(bestPurchaseOffer([sp('A', 12000, old), sp('B', 12000, newer)])!.supplierName, 'B');
expect(suggestedSellPrice([sp('X', 12345, d1)], marginPercent: 10), 13600); // 13579.5 → up to 136 DA
expect(isBelowCost(sellCentimes: 11900, costCentimes: 12000), isTrue);
expect(formatDzd(18000, 'ar'), '180 دج'); expect(formatDzd(18000, 'fr'), '180 DA');
```
- [ ] **Step 2:** Push; CI `test` job FAILS on missing symbols.
- [ ] **Step 3:** Implement the signatures above.
- [ ] **Step 4:** Push; CI green.
- [ ] **Step 5:** Commit `feat(domain): supplier price recommendation and suggested sell price`.

### Task 3: Local database + catalog service

**Files:**
- Create: `lib/data/database.dart`, `lib/services/catalog_service.dart`
- Test: `test/services/catalog_service_test.dart` (uses `AppDatabase(NativeDatabase.memory())`)

**Interfaces:**
- Produces (Drift tables, all ids are UUID v4 `String`, every row has `createdAt`, `updatedAt`, `deviceId` for phase 2 sync):
  - `products(id, nameAr, nameFr?, unit, minStock, marginPercent default 20, lastPurchaseAt?, lastPurchaseSupplierId?, lastPurchaseCostCentimes?, lastSaleAt?, lastSalePriceCentimes?)`
  - `product_barcodes(productId, code UNIQUE, generated bool)`
  - `product_images(id, productId, localPath, position, isMain)` — max 6 per product; images compressed JPEG ≤ 800px (~100 KB)
  - `product_prices(productId, tier in {retail, semiWholesale, wholesale}, priceCentimes)`
  - `suppliers(id, name, phone?, whatsapp?, viber?, email?)`
  - `supplier_prices(productId, supplierId, unitCostCentimes, updatedAt)` unique (productId, supplierId)
  - `products.tracksExpiry bool default false`, `products.expiryAlertDays int default 30`
  - `batches(id, productId, expiresOn date?, lotNumber?, purchaseLineId?, createdAt)` — one per purchase line of an expiry-tracked product; a single implicit batch per product otherwise
  - `stock_movements(id, productId, batchId, qty (+in/−out, int), kind in {purchase, sale, adjust}, refId, at)`
  - `sales`, `sale_lines`, `purchases`, `purchase_lines` (columns as needed by Tasks 4–5)
- `CatalogService(AppDatabase db)`:
  - `Future<String> saveProduct(ProductInput input)` — throws `DuplicateBarcodeException(code)` if any barcode belongs to another product.
  - `Future<void> setSupplierPrice(String productId, String supplierId, int unitCostCentimes)` — upsert, `updatedAt = now`.
  - `Future<List<SupplierPrice>> supplierPrices(String productId)`
  - `Future<ProductView> productView(String productId)` — includes tiers, supplier prices, `best` (bestPurchaseOffer), `suggestedSellCentimes`, last purchase/sale fields, `stock` (sum of movements).
  - `Future<ProductView?> findByBarcode(String code)`
  - `Future<String> generateBarcode(String productId)` — uses `nextInternalEan13` from `lib/domain/barcode.dart`, retries on collision, stores with `generated: true`.
  - `Future<void> addImage(String productId, String localPath)` (throws `TooManyImagesException` past 6), `setMainImage`, `reorderImages`, `removeImage`.

- [ ] **Step 0: Failing domain test** `test/domain/barcode_test.dart`: `ean13CheckDigit('200000000001') == 5` (EAN-13 weights 1/3), `nextInternalEan13(seq: 1)` starts with `'20'` (prefixes 21–29 are reserved for weighing scales), is 13 digits and `isValidEan13` is true; `isValidEan13('6130000012345')` validates real codes. Implement `int ean13CheckDigit(String twelveDigits)`, `bool isValidEan13(String code)`, `String nextInternalEan13({required int seq})` in `lib/domain/barcode.dart`.
- [ ] **Step 1: Failing tests:** `generateBarcode` on a product without barcode returns a valid 13-digit code starting with `20` and `findByBarcode` finds it; adding a 7th image throws `TooManyImagesException`; save product with 3 supplier prices → `productView` has `best.supplierName == 'أيوب'`, `suggestedSellCentimes == 18000`, `stock == 0`; saving a second product with an existing barcode throws `DuplicateBarcodeException`; `setSupplierPrice` twice for same pair keeps one row with the new cost.
- [ ] **Step 2:** Push; CI fails.
- [ ] **Step 3:** Implement tables + service (build_runner generates `database.g.dart` in CI; commit the generated file is NOT required — CI generates it).
- [ ] **Step 4:** Push; CI green.
- [ ] **Step 5:** Commit `feat(data): local database and catalog service`.

### Task 4: Purchases

**Files:**
- Create: `lib/services/purchase_service.dart`
- Test: `test/services/purchase_service_test.dart`

**Interfaces:**
- Consumes: `CatalogService`, `AppDatabase`, `bestPurchaseOffer`.
- Produces: `PurchaseService(AppDatabase db)` with
  - `PurchaseLineInput(productId, qty, unitCostCentimes, {DateTime? expiresOn, String? lotNumber})` — `expiresOn` required when product `tracksExpiry` (else `MissingExpiryException`).
  - `Future<String> recordPurchase({required String supplierId, required List<PurchaseLineInput> lines, DateTime? at})` — one transaction: create a batch per line, insert purchase + lines, `+qty` stock movements, upsert supplier price to the line cost, set product `lastPurchaseAt/SupplierId/CostCentimes`.
  - `PurchaseProfitPreview previewProfit(List<PurchaseLineInput> lines, {PriceTier tier = PriceTier.retail})` (async, reads current tier prices): per line `unitProfitCentimes = tierPrice − unitCost`, `marginPercent`, `lineProfitCentimes = unitProfit × qty`, `belowCost` flag; totals `expectedProfitCentimes`, `expectedMarginPercent`.
  - `Future<Map<String, List<ProposedOrderLine>>> proposeOrder(List<({String productId, int qty})> items)` — groups items by `bestPurchaseOffer` supplierId; items with no supplier go under key `''`.

- [ ] **Step 1: Failing tests:** purchase 20 × زيت from حسام at 12500 → stock 20, حسام's price becomes 12500, `lastPurchaseSupplierId` = حسام; `proposeOrder` for زيت + a product without suppliers → keys `{ayoubId, ''}`; qty ≤ 0 throws `ArgumentError`; `previewProfit` for 20 × زيت at cost 12000 with retail 18000 → line profit 120000, unit margin 50%, total expected 120000; a line whose retail 11000 < cost 12000 → `belowCost == true` and negative profit.
- [ ] **Step 2–5:** fail on CI → implement → green → commit `feat(purchases): purchase invoices update supplier prices and stock`.

### Task 5: Sales with payments and loss protection

**Files:**
- Create: `lib/domain/payment.dart`, `lib/services/sale_service.dart`
- Test: `test/domain/payment_test.dart`, `test/services/sale_service_test.dart`

**Interfaces:**
- Produces:
  - `enum PaymentMethod { cash, card, debt, mixed }`
  - `class Payment { final PaymentMethod method; final int cashCentimes, cardCentimes, debtCentimes; final String? cardReference; final String? customerId; }`
  - `void validatePayment(Payment p, int totalCentimes)` — throws `PaymentMismatchException` unless parts sum to total; `debt > 0` requires `customerId`.
  - `SaleService(AppDatabase db)`: `Future<SaleResult> recordSale({required List<SaleLineInput> lines, required Payment payment, required bool allowBelowCost})` where `SaleLineInput(productId, qty, unitPriceCentimes)`; throws `BelowCostException(productId)` when a line is below its **actual last purchase cost** (fallback highest supplier cost) and `allowBelowCost` is false; writes `−qty` movements taken from batches **FEFO** (earliest `expiresOn` first, split across batches when needed); throws `ExpiredBatchException` if only expired stock remains and `allowExpired` is false; sets `lastSaleAt/lastSalePriceCentimes`; `SaleResult.negativeStockProductIds` lists lines that went below zero.
  - `Future<List<BatchView>> expiringSoon({required DateTime today})` and `expired(...)` (simple lists; full alerts UI in phase 4)
  - `Future<CashSummary> daySummary(DateTime day)` → `cashCentimes`, `cardCentimes`, `debtCentimes`, `profitCentimes` (profit uses actual last purchase cost, not the cautious highest cost).

- [ ] **Step 1: Failing tests:** mixed 10000 cash + 8000 card on total 18000 OK; 10000 + 7000 → `PaymentMismatchException`, no rows written; selling زيت at 11000 when cost 12000 → `BelowCostException`, with `allowBelowCost: true` succeeds; selling 25 with stock 20 → success and `negativeStockProductIds` contains زيت; FEFO: batches 10 exp 2026-12-10 and 10 exp 2027-01-05, sell 12 → 10 from the December batch, 2 from January; `expiringSoon(today: 2026-11-30)` lists the December batch (within 30 days); `daySummary` after one cash sale 18000 and one card sale 18000 (cost 12000 each) → cash 18000, card 18000, profit 12000.
- [ ] **Step 2–5:** fail → implement → green → commit `feat(sales): sales with cash/card/debt/mixed and loss protection`.

### Task 6: Arabic/French localization and theme

**Files:**
- Create: `l10n.yaml`, `lib/l10n/app_ar.arb`, `lib/l10n/app_fr.arb`, `lib/ui/theme.dart`, `lib/ui/shell.dart`
- Modify: `lib/main.dart`
- Test: `test/ui/locale_test.dart`

**Interfaces:**
- Produces: `AppLocalizations` (generated), `buildTheme(Brightness)`, `AppShell` with navigation: المنتجات/Produits, البيع/Vente, الشراء/Achats, الموردون/Fournisseurs; `LocaleController` (ValueNotifier<Locale>) persisted in DB table `settings`.

- [ ] **Step 0 (owner approval gate):** Before this task, send the owner the logo proposal and the 3 key screen mockups (product card, sale screen, purchase/supplier comparison) as an artifact; apply the approved colors/logo here. Without approval, use neutral placeholder tokens and mark them `// TODO(branding)`.
- [ ] **Step 1:** Failing widget test: default locale `ar` → `Directionality.of(context) == TextDirection.rtl` and nav label `البيع`; after `LocaleController.value = Locale('fr')` → `ltr` and `Vente`.
- [ ] **Step 2–5:** fail → implement → green → commit `feat(ui): Arabic/French localization, RTL, theme shell`.

### Task 7: Screens — products, suppliers, purchase, sale

**Files:**
- Create: `lib/ui/products/product_list_page.dart`, `product_detail_page.dart`, `lib/ui/suppliers/supplier_page.dart`, `lib/ui/purchases/purchase_page.dart`, `lib/ui/sales/sale_page.dart`, `lib/ui/common/barcode_input.dart`
- Test: `test/ui/product_detail_test.dart`, `test/ui/sale_page_test.dart`

**Interfaces:**
- Consumes: `CatalogService`, `PurchaseService`, `SaleService`, `formatDzd`.
- `ProductImagePicker` (image_picker): camera or gallery on Android, file picker on Windows; compresses to ≤ 800px JPEG and stores in app documents dir; image shown on product card, sale lines and search results (placeholder icon when none).
- `SaleShortcuts` (Flutter `Shortcuts`/`Actions`): F1 help overlay, F2 focus barcode, F4 edit qty, F8 cycle payment method, F9 confirm, Esc cancel, +/− qty, Delete remove line, ↑/↓ move selection; focus returns to barcode field after each action; buttons show their key.
- `BarcodeInput`: on Windows a focused text field (USB scanner types + Enter); on Android adds a camera button (mobile_scanner, torch toggle).

- [ ] **Step 1:** Failing widget tests: product detail for the spec example shows `أفضل سعر: أيوب 120 دج` (ar) and suggested `180 دج`, supplier with no price shows `—`; sale page: scanning a known barcode adds a line at the retail tier price; choosing «بطاقة/Carte» shows the optional reference field; pressing F9 confirms the sale and focus returns to the barcode field; F8 cycles cash→card→debt→mixed; + on the selected line increases qty by 1; a below-cost line shows a warning and the confirm button asks for override (only if user has permission flag `allowBelowCost`, default true in phase 1).
- [ ] **Step 2–5:** fail → implement → green → commit `feat(ui): product, supplier, purchase and sale screens`.

### Task 8: Release builds

**Files:**
- Create: `.github/workflows/release.yml`, `README.md` (Arabic install notes)

- [ ] **Step 1:** `release.yml` on tag `v*` and `workflow_dispatch`: Windows zip (as in CI) + Android: if all four signing secrets exist, decode keystore, build `flutter build apk --release`, upload `mlk-sync-store-<tag>.apk`; else skip with a notice. Always also upload the debug APK (`com.mlk.syncstore.debug`).
- [ ] **Step 2:** Run via `workflow_dispatch` (gh api POST `/actions/workflows/release.yml/dispatches`, ref `feat/phase1-foundation`).
- [ ] **Step 3:** Verify run success and artifacts listed; send the owner the artifact download links.
- [ ] **Step 4:** Commit `ci: release workflow with optional signing`. Open a PR to `main` for the owner; do **not** merge.
