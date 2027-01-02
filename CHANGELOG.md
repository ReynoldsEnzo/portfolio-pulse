# Changelog

## v1.13.0 — Sync Conflict Diff Viewer, Modular Broker PDF Profiles, APK Signing Verification & 10k-Tx Scale

- **Visual Sync Conflict Diff Viewer (Google Drive, WebDAV & SAF)**:
  - Added `PortfolioDiffEngine` and `SyncConflictDiffSheet` so users facing a Drive, WebDAV, or SAF conflict can inspect exact local vs remote added/modified/removed transactions, accounts, securities, plans, watchlists, and wealth deltas (with full Discreet Mode masking and EN/FR/DE localizations) before choosing Keep Local, Keep Remote, or Save Local Copy & Pull Remote.
  - Hardened `SyncCoordinator.saveLocalCopyAndPullRemote` with fresh actor-locked byte/MD5 re-snapshotting, `expectedLocalMd5` concurrency guards, and guaranteed `isSyncing` cleanup on copy errors.
- **Modular Broker PDF Extractor Registry & Scale Performance**:
  - Refactored `BrokerPdfImporter` into a modular per-broker profile registry with dedicated extractors and golden fixtures for **Trade Republic**, **Interactive Brokers (IBKR)**, **DEGIRO**, **BoursoBank / Boursorama**, **Scalable Capital**, **ING (DE)**, **Comdirect**, and **Swissquote**, plus a hardened generic fallback (fixing DEGIRO O(N²) ReDoS, ING FX quote-leg misclassification, and Comdirect pre-tax vs post-tax total selection).
  - Added `TransactionSearchIndex` and optimized analytics/codec hot paths (`_MonotonicPriceCursor`, `Queue`-based FIFO lots, fast XIRR derivative, XML/Protobuf parsing) verified with 10,000-transaction multi-year scale benchmarks.
- **Desktop Parity, Cryptographic APK Verification & CI**:
  - Added a 5-fixture Portfolio Performance Desktop golden-corpus parity suite verifying XML, ZIP, and Protobuf numerical equivalence across multi-currency FX, stock splits, dividends/spin-offs, depot transfers, margin/shorts, and nested taxonomies.
  - Added native Android `ApkSignatureVerifier` (`GET_SIGNING_CERTIFICATES` on API 28+ with API 23–27 fallback + compile-time `RELEASE_SIGNING_CERT_SHA256` pinning verified via `apksigner` in `release.yml`) so the in-app updater refuses any APK whose signing certificate does not match the installed release key.
  - Added Android instrumented tests (`NativeEncryptedStore`, `PortfolioPulseWidgetProvider`, `SafUriValidator`), verified real macOS Xcode iOS `--no-codesign` builds on `macos-15-intel`, and upgraded GitHub Actions to SHA-pinned Node 24-compatible versions.

---

## v1.12.1 — Biometric Unlock Fix & Editorial Swiss Wealth Redesign

- **Biometric Unlock Fix**:
  - Fixed an infinite fingerprint/biometric prompt loop on real Android and iOS devices caused by `BiometricPrompt` resolving `authenticate()` while the activity was still in `AppLifecycleState.inactive` before the OS overlay finished dismissing.
  - Added `BiometricGatePhase.pendingResumeUnlock`, `backgroundedDuringAuth` tracking, bounded resume timeout, lifecycle reconciliation, and disabled `stickyAuth` so valid unlocks complete in a single prompt while background-during-auth attacks still fail closed.
- **Editorial Swiss Wealth Redesign**:
  - Replaced the blue-slate / Indigo-Cyan gradient theme with a warm alabaster paper (`#F6F4EE`) light mode, matte warm charcoal (`#111110`) dark mode, Swiss pine forest & antique brass accents, restrained 10-hue editorial chart palette, serif display headings/hero balances, and `tabularFigures` across all numeric displays.
  - Un-boxed the Dashboard hero wealth balance and interactive chart directly onto the canvas with borderless underline period tabs, converted holdings into a clean hairline-divided ledger sheet with stone monograms, decluttered the AppBar and Tools hub, removed decorative gradients across charts and the lock screen, and harmonized the Android home-screen widget.

---

## v1.12.0 — Architecture, Financial Conservation, Security & Cross-Platform Hardening

- **Single-Writer Actor, Sync & Storage Integrity**:
  - Migrated `PortfolioController`, `SyncCoordinator`, `QuoteRefreshService`, and `PortfolioFilesService` onto a single-writer epoch-guarded actor (`runActorCommand`, `runActorCommandIfCurrent`, `StalePortfolioEpochException`) with per-backend sync state (`localMd5`, `driveLastSyncedMd5`, `webdavLastSyncedMd5`, `safDirty`) and two-layer sidecar quote provenance (`hydrateQuotesCache` split/boundary detection + atomic non-merging saves).
  - Hardened WebDAV (`_resolveFileUri` base-path containment & `userInfo`/query/fragment rejection, PROPFIND `<D:propstat>` status & literal `%` decoding, size-aware upload timeouts, deleted-remote & post-PUT ETag resilience) and Google Drive (HTTP 401 token refresh retry, `*.googleapis.com` redirect pinning, `signOut`/`openSession` serialization, `trashed` detection, `.xml` extension preservation, and fail-closed `remoteMd5 == null` conflict checks).
  - Hardened `PortfolioStorageRepository` with UTC atomic backups (DST-safe), automatic quarantine/recovery of corrupt cache JSON, fail-closed SAF conflict checks, and quote service 429 FX deduplication, bounded response streaming, CoinGecko date normalization, and exact minor-unit currency handling.
- **Financial Analytics Engine & Conservation Laws**:
  - Fixed TTWROR denominators for margin (negative cash, positive equity), short positions, and leveraged wipeouts; fixed XIRR 1-day EOD inflow & Day-1 chart IRR damping; fixed unquoted foreign-currency FX valuation; and fixed `fromTransfer` short-lot realized P&L and volatility annualization.
  - Eliminated K× multi-portfolio dividend forecast/YoC multiplication, fixed `EnvelopeFilter` unreferenced-account dividend/tax/fee misattribution after depot transfers, aligned same-day sell + transfer FIFO ordering, conserved delayed in-transit cash in `StatementOfAssets`, fixed signed long/short cost-basis ratios, and eliminated O(N²) analytics hotspots (including FX triangulation caching and calendar-day `statementKey` invalidation).
- **Native Android/iOS Security, Updater & CI**:
  - Replaced `BiometricLockGate` ad-hoc flags with an exhaustive `(phase, lifecycle)` state machine, enforced `PortfolioReauthProof` for both decrypt and re-encrypt, serialized concurrent `BiometricLockService` auth calls, and made `SecureVaultService` WebDAV credential updates atomic.
  - Hardened Android `MainActivity` (SAF `closeWithError`, `ActivityNotFoundException` cleanup, READ-only persistable permission fallback, off-UI-thread I/O), `NativeEncryptedStore` (AES-GCM AAD `enc:v2:` with legacy migration and `KeyPermanentlyInvalidatedException` recovery), `PortfolioPulseWidgetProvider` (preserve encrypted payload on transient Keystore errors, synchronous commits, broadcast DoS guard), and `PortfolioPulseBackgroundWorker` (API 23 compatibility, synchronous `commit()`, ticker dedup, finite checks).
  - Hardened iOS `PrivacyOverlayManager` (app-switcher veil whenever biometric lock is enabled, high-Z-order per-scene overlay windows) and `GitHubUpdateService` (strict repo/release URL pinning, downgrade guard, atomic verified temp-file rename, stream cleanup); enforced fatal Android `NewApi` lint and Gradle 9 configuration-cache-safe FOSS dependency verification.
- **Parsers, Precision Formatting & UI Polish**:
  - Hardened XML, Protobuf, and PDF codecs (DAG/element-dedup caps, iterative taxonomy traversal, calendar-date rollover rejection, `emittedAccountTx` unpaired preservation, `client.version` encryption guard, `SecurityEvent.splitRatio` finiteness, and `BrokerPdfImporter` column/space-grouped number, summed fee/tax, and `SELL` detection fixes).
  - Scoped price alerts per portfolio entry (with migration and automatic WorkManager sync on security create/edit/retire), unified `PortfolioScreenGuard`, made transaction/account/plan/security editors lossless, failed closed on stale `internalId`/deleted-account DCA execution, preserved up to 8 fractional share digits without scientific notation, decoupled FIRE slider max bounds, plugged Taxonomies Discreet Mode leaks, and localized remaining fallback strings across EN/FR/DE.

---

## v1.11.1 — Full Audit Hardening: Concurrency, Sync/SAF, Financial Engine, Codecs & Cross-Platform Polish

- **Data Integrity, Concurrency & Storage**:
  - Serialized all `PortfolioController` mutations and persistence through a single FIFO chain (`runSerializedMutation` / `mutateClient`), serialized `createManualBackup` through `_enqueueWrite`, and prevented `restoreSnapshot` from bumping `_portfolioEpoch` before backup decode/restore succeeds.
  - Eliminated scope-filter edit/delete corruption via canonical live transaction resolution (`buildScopedUnifiedTransactions` / `resolveCanonicalTransaction`) and unified envelope dividend ownership rules so unrelated portfolios never steal shared-account dividends.
  - Fixed iOS container relocation with `PortfolioFileEntry.relativePath` rebasing, aligned local `.xml`/`.portfolio` filename extensions & `zipEntryName` across `replaceFileBytesAtomic`, `restoreBackup`, and SAF reloads, and added strict SAF conflict detection + rollback ordering (`SafTruncationPolicy`).
- **Cloud Sync, Passwords & Quotes**:
  - Implemented true bidirectional WebDAV sync with fail-closed missing-ETag handling, cleared `hasUnsyncedChanges` and updated sync baselines on `SyncStatus.upToDate` (Drive & WebDAV), cleared stale Keystore passwords on decrypted reloads/restores, and surfaced structured password prompts when Desktop encryption passwords change across Drive, WebDAV, and SAF.
  - Filtered Google Drive folders (`mimeType != 'application/vnd.google-apps.folder'`) and added `nextPageToken` pagination; fixed Drive conflict "Save copy" error handling & banner dismissal.
  - Fixed `hydrateQuotesCache` to preserve CoinGecko daily history and `MANUAL` + `latestFeed` quotes across restarts, recomputed Yahoo split/dividend `'max'` overlap ratios before rescaling pre-`'max'` manual prices, and surfaced quote-refresh errors via both pull-to-refresh and the AppBar button.
- **Financial Math, Codecs & PDF Importer**:
  - Fixed TTWROR unfunded-buy/overdraft handling, multi-bracket XIRR convergence, DST-aware Yahoo quote dates, FIRE inflation & withdrawal-tax modeling, dividend 90-day ex-div lookback, `StatementOfAssets` unit FX / in-transit cash / unpaired `transferOut` shorts / `transferIn` short cover, same-day chained transfers (`P1 → P2 → P3`), unnormalized taxonomy sibling weights (`kommer.xml`), `N - 1` Sortino & zero-downside outperformer caps, and negative-category rebalance weights.
  - Hardened XML & Protobuf codecs against DAG/recursion/size DoS (100 MB cap, anchor-once XStream refs, `maxPreservedNodes`, exact scientific-notation `PDecimalValue`, `nanos`, `transferIn` & `otherUpdatedAt` preservation, `sharesRaw: 0` on paired Buy/Sell account legs, and invalid FX rate rejection).
  - Hardened `BrokerPdfImporter` with a single-pass 20 MB bounded tokenizer, bounded `readArray()` nesting depth, ISO 6166 Luhn ISIN validation, valid calendar-date scanning, summed fees/taxes, gross-to-net (`montant brut`) adjustment, and non-negative clamping.
- **Android, iOS & UI Polish**:
  - Split Android notification permission request codes, settled `pendingSafResult` in `onDestroy()`, guarded executor submissions against `RejectedExecutionException`, deduplicated `BackgroundAlertsScheduler` prompts & hashed DCA plan IDs (preserving Discreet Mode privacy), and pruned stale `SharedPreferences` cooldown keys in `PortfolioPulseBackgroundWorker`.
  - Hid the GitHub APK updater card on iOS, localized `Info.plist` `NSFaceIDUsageDescription` and biometric unlock prompts, removed remaining hardcoded French error strings, and aligned `User-Agent` headers to `PortfolioPulse/1.11.1`.
  - Eliminated infinite spinners on locked portfolios and analytics screens, added depth > 1 taxonomy rendering & negative pie-section clamping, removed benchmark `.take(8)` truncation, scaled FIRE simulator sliders dynamically for non-EUR/large portfolios, fixed sub-$1 price chart scaling/labels, fixed WebDAV status badges & upload button sync locking, eliminated `"-0.00 €"` negative-zero formatting, and isolated malformed stored price alerts.

---

## v1.11.0 — Deep Security, Financial Math, Sync & Architecture Hardening + Official FOSS Releases

- **Security & Privacy Hardening (Android & iOS)**:
  - Encrypted Android home-screen widget and WorkManager background alert preferences with hardware-backed Android Keystore AES-256-GCM (`NativeEncryptedStore`, fail-closed, scrubbing legacy plaintext keys) and cleared widget/worker state on portfolio deletion, blank/demo creation, or failed unlock.
  - Applied `NotificationCompat.VISIBILITY_PRIVATE` with localized redacted lock-screen `publicVersion` across foreground and background alerts, plus Discreet Mode masking for DCA reminder payloads.
  - Enforced fail-closed cold-start `FLAG_SECURE` in `MainActivity.onCreate()`, strict `content://` + non-self-provider SAF URI validation (`SafUriValidator`), separate SAF/PDF executors with PDF size/page/character caps, and bounded HTTP reads in `PortfolioPulseBackgroundWorker`.
  - Closed the `BiometricLockGate` in-app-auth lifecycle bypass, enforced fail-closed biometric toggles & strict-biometric enrollment checks, hardened `SecureVaultService` (`resetOnError: false`, iOS `unlocked_this_device`, iCloud backup exclusion), and improved `AppLogger` redaction (`content://`, paths with spaces, bare hostnames).
  - Added iOS `PrivacyOverlayManager` (`SceneDelegate` / `AppDelegate`) for app-switcher & screen-capture protection and gated iOS Google Sign-In on verified `GIDClientID` + `CFBundleURLTypes` configuration.
- **Financial Math, Multi-Currency & Quotes**:
  - Added full minor-unit currency support (`GBp`/`GBX`, `ZAc`, `ILA`, `USc`, `EUc`) and BFS cross-pair FX triangulation in `PortfolioClient`, preventing 100x valuation errors and eliminating 1:1 fallbacks across 40+ currencies.
  - Solved XIRR in dimensionless log-return space (`u = x * maxT`) with exact `-100%` handling on total wipeouts, fixed month-end overflow in `resolvePeriodStart`, fixed FIRE negative-return scenario ordering, fixed share-scaled Yield on Cost & dividend projections, and prevented stock-split crash cliffs via automatic full-history refetch & earliest-transaction backfill.
  - Preserved carried-over FIFO lots on single-portfolio depot transfers without booking fake realized gains, handled delayed transfers and negative wealth in TTWROR, added FX conversion & 1-day baseline alignment to benchmarks, fixed correlation matrix DST/base-currency/no-backfill sampling, and eliminated fee/tax double-counting.
- **Codecs, PDF Importer, Sync & Updater**:
  - Added Protobuf wire-type validation, taxonomy cycle guards, preserved account assignment fields, and strict unpaired `BUY`/`SELL` decoding; preserved XML seconds, CDATA, whitespace-only leaf strings, legacy XStream dates, and Zip-Slip validation; rejected unknown encryption method bytes fail-closed.
  - Hardened `BrokerPdfImporter` against `DD.MM.YYYY` false US-decimal triggers (1000x price bug), boilerplate/ETF-name misclassification, and currency detection errors.
  - Fixed Google Drive v3 download integrity verification (`md5Checksum` + size + post-meta checks) and upload preconditions, closed WebDAV TOCTOU & weak-ETag fail-open races, cleared stale Keystore passwords on decrypted SAF/remote reloads, and fixed SemVer 2.0.0 pre-release & compound ABI + FOSS flavor selection in `GitHubUpdateService`.
- **Architecture, UI Performance & Official FOSS Builds**:
  - Decomposed `PortfolioController` into dedicated services (`PortfolioCrudService`, `PortfolioFilesService`, `SyncCoordinator`, `QuoteRefreshService`, `HomeWidgetSyncService`), split domain models into focused modules, and replaced UI-thread `statSync()` / non-virtualized lists with async metadata & `SliverList.builder`.
  - Fixed cross-portfolio backup restore races, 1-tap delete confirmations, cross-currency `TransactionEditorScreen` FX handling, international number parsing (`1.234,56`, `1 234,56`, `1,234.56`), and all Discreet Mode chart tooltip & screen leaks.
  - Tightened ProGuard/R8 rules, hardened `scripts/generate_release_keystore.sh` & CI `java.util.Properties` escaping (PKCS12 single-password), added Gradle `:app:verifyFossDependencies` to CI, and published official Google-free FOSS APKs alongside standard APKs in GitHub Releases.

---

## v1.10.6 — CI/Release Hygiene, Android & Sync Hardening, Analytics/Parser Edge Cases & UI Polish

- **CI & Release Hygiene**:
  - Separated `--split-debug-info` outputs for universal vs. split-per-ABI builds (`symbols-universal` / `symbols-split` + R8 `mapping.txt`) and uploaded them as workflow artifacts instead of overwriting/discarding them.
  - Added automated tag vs. `pubspec.yaml` version verification in `.github/workflows/release.yml` and aligned published APK filenames with `README.md` (`portfolio-pulse-vX.Y.Z-<abi>.apk`).
  - Pinned `intl: ^0.20.2` in `pubspec.yaml`, enabled `flutter analyze` across `packages/**`, added Android Kotlin JVM unit tests to CI, and eliminated CLI password exposure in `scripts/generate_release_keystore.sh` (`-storepass:env` / `-keypass:env` + `umask 077`).
- **Android & Sync Hardening**:
  - Added Android 12+ `android:dataExtractionRules="@xml/data_extraction_rules"` excluding all domains from cloud backups and device-to-device transfers.
  - Switched `MainActivity.onDestroy()` from `bgExecutor.shutdownNow()` to graceful `bgExecutor.shutdown()` so active SAF writes finish cleanly.
  - Added per-chunk stall timeouts, total transfer deadlines, and bounded response drains across Google Drive and WebDAV sync streams, plus HTTPS-only redirect hop validation in `GitHubUpdateService`.
  - Added JUnit 4 JVM unit tests for `PortfolioPulseBackgroundWorker` (minor-unit currency normalization, DCA recurrence/day clamping, Yahoo/CoinGecko JSON parsing, and alert threshold triggers), and hardened concurrent quote-refresh/sync isolation.
- **Analytics, Codec & Parser Edge Cases**:
  - Handled negative boundary wealth accurately in XIRR/TTWROR, excluded synthetic envelope dividend sweeps from dragging `investedCapital` downward, and fixed FIFO same-day timestamp ordering & short-sell/cover lot accounting.
  - Added ZIP local header signature, CRC-32, and uncompressed size integrity verification in `PortfolioXmlCodec`, plus forward XStream section/entity materialization on non-standard XML section order.
  - Hardened `BrokerPdfImporter` against newline number bleeding, EU/US/apostrophe thousands-separator ambiguity, and overlapping/same-ISIN multi-order statements.
- **UI Polish**:
  - Fixed unreadable white text in Light Mode on `MonthlyReturnsHeatmap` and the `RiskAndFeesScreen` correlation matrix via WCAG contrast selection (`AppColors.contrastingTextOn`).
  - Memoized `RiskAndFeesScreen` analytics in `riskAndFeesAnalyticsProvider` strictly scoped to `filteredClientProvider` (zero heavy computation in `build()`).
  - Included `INTEREST_CHARGE`, `FEES_REFUND`, and `TAX_REFUND` in `TransactionsScreen` filters, icons, and search.
  - Improved `SecurityDetailScreen` chart markers (excluded internal transfers, fixed day-normalized `lastDate` clipping, stripped fees/honored `GROSS_VALUE` forex execution prices, interpolated & sorted X positions, and added marker tooltips).

---

## v1.10.5 — Deep Audit Hardening (Codec Integrity, Analytics Accuracy, Security/Sync & Flutter UI Lifecycle)

- **Codec & Storage Integrity**: Fixed XML/Protobuf round-trip edge cases (transaction units, cross-entries, preserved fields), hardened queued storage writes and backup/restore race conditions, and improved portfolio controller sync & file mutation safety.
- **Financial Analytics Accuracy**: Hardened envelope filtering, TTWROR/IRR/risk/statement/reporting/FIRE calculations, and single-isolate analytics provider state handling.
- **Security, Sync & Android Background Hardening**: Strengthened `BiometricLockGate`, Google Drive sync, GitHub APK updater & FileProvider paths (`file_paths.xml`), `MainActivity` native bridge, and `PortfolioPulseBackgroundWorker` DCA/alert execution.
- **Flutter UI Lifecycle & UX Stability**:
  - Eliminated premature `TextEditingController.dispose()` after `showDialog` / `showModalBottomSheet` across all modal forms (`dashboard_dialogs`, `settings_dialogs`, `settings_sync_actions`, `security_detail_screen`, `alerts_screen`, `accounts_and_plans_screen`, `taxonomies_screen`) by encapsulating them in dedicated `StatefulWidget`s.
  - Fixed `DropdownButtonFormField` `AssertionError` in `PerformanceScreen` when switching portfolios or when the selected benchmark security is no longer in the top 8.
  - Added `_isSaving` anti-double-tap lock & `try/catch` error handling in `TransactionEditorScreen`, prevented orphan securities on cancelled PDF imports (atomic save + rollback on error), and added confirmation + anti-double-tap guard for DCA execution in `AlertsScreen`.
  - Fixed missing `mounted` checks after `await` across Settings, Transaction Editor, and Alerts screens, and eliminated the `_load()` / `addRule()` race condition in `PriceAlertsNotifier`.

---

## v1.10.4 — Lossless XML Parity, SAF Queue Safety, Quote Hygiene, Fail-Closed Signing & True FOSS Build

- **Full-document lossless XML round-trip & strict XStream resolution**: Preserves unknown XML children, entity/root attributes, `exDate`, and cross-section XStream references across every entity type (`client69.xml`, `kommer.xml`, ID & relative XPath fixtures), and throws `FormatException` instead of silently dropping transactions when a required XStream reference cannot be resolved.
- **Queued SAF write safety**: Serialized `saveClient`, `convertEntryFormat`, and `restoreBackup` operations now re-read fresh registry metadata inside the write queue, preventing false `SafConflictException` errors on rapid back-to-back edits and preserving concurrent WebDAV ETag / Drive metadata updates.
- **Quote service feed hygiene & sidecar cache**: Fetches only Yahoo (`YAHOO` / `YAHOO-ADJUSTEDCLOSE` / unset) and CoinGecko feeds (leaving desktop feeds untouched), writes `regularMarketPrice` strictly to `<latest>` (never overwriting historical bars), aligns daily bar dates to the exchange timezone (`gmtoffset`), normalizes minor currency subunits (`GBp`/`GBX`, `ZAc`, `ILA`) while rejecting cross-currency mismatches, and stores fetched quotes in a sidecar cache by default (with an opt-in setting to persist them into `.portfolio`).
- **Fixed GitHub Release workflow & fail-closed release signing**: Mapped `ANDROID_KEYSTORE_BASE64` to a job-level `HAS_KEYSTORE` env variable so `release.yml` evaluates cleanly on GitHub Actions, validated all signing secrets, and removed the silent debug-signing fallback in `android/app/build.gradle.kts` (release builds now fail when `android/key.properties` is missing unless `-PallowUnsignedRelease=true` is explicitly passed for unsigned F-Droid builds).
- **Truly Google-free FOSS / F-Droid build**: Extracted Google Drive sync into swappable local packages (`packages/portfolio_pulse_drive_sync` and zero-dependency `packages/portfolio_pulse_drive_sync_foss`) paired with `pubspec_overrides.foss.yaml`, split Google ProGuard rules into `proguard-google.pro`, added a fail-closed `:app:verifyFossDependencies` Gradle guard, and added automated FOSS verification in CI.

---

## v1.10.3 — Reliability & Data Integrity Hardening (Startup Recovery, Biometric Gate, XStream XML, SAF, WebDAV & Protobuf)

- **Startup recovery UI (no more infinite spinner)**: If opening a portfolio fails at launch (missing/changed AES-256 password, invalidated Keystore, or corrupted XML), the Home screen now renders a full recovery screen displaying error details, inline AES-256 unlock, portfolio switching, `.bak` snapshot restoration, and Settings access.
- **`BiometricLockGate` preserves navigation & form state**: Keeps the app / `Navigator` subtree permanently mounted under `Offstage` + `ExcludeSemantics` + `AbsorbPointer` + `ExcludeFocus` beneath opaque overlays so switching apps, opening Android SAF/PDF pickers, or enabling biometric lock in Settings never destroys active routes, wipes unsaved form input, or triggers a second biometric prompt.
- **Lossless Portfolio Performance Desktop XML round-trip**: Resolves and rewrites XStream `ID_REFERENCES` (`reference="42"`) and relative XPaths inside preserved `<dashboards>`, `<settings>`, and `<security>` children into valid backward relative XPaths, strips stale numeric IDs, preserves root section order (`<dashboards>` → `<properties>` → `<settings>`), and adds full `<events>` (`Security.events`) XML ↔ Protobuf parity.
- **Atomic encryption & format conversion**: `convertActivePortfolioFormat` now stages, validates/writes SAF, creates a `.bak` backup, renames `.xml` ↔ `.portfolio` extensions, and updates the Keystore password **only after** persistence succeeds, while warning before lossy XML ↔ Protobuf conversions (`LossyFormatConversionException`).
- **SAF offline-edit conflict protection**: `loadFromEntry` detects divergence when `hasUnsyncedChanges` is true and surfaces a `SafConflictException` + Dashboard conflict banner instead of silently overwriting unsynced local edits on relaunch.
- **WebDAV percent-encoding fix**: Switched `_resolveFileUri` to RFC 3986 `Uri.resolve(...)` so Nextcloud/WebDAV folders and filenames containing spaces or accents never double-encode (`%20` → `%2520`).
- **Bank transfer editor fix**: Properly initializes `_targetAccountUuid` from `crossEntry.accountToUuid` when editing an existing transfer (`Account A → C`) and safely swaps target if source is changed.
- **Protobuf negative decimal fix**: Fixed `_bigIntToBigEndianSigned` to emit minimal big-endian two's-complement bytes matching Java `BigInteger.toByteArray()` for negative decimals instead of throwing `StateError`.

---

## v1.10.2 — International English Fallback, Narrow-Screen Layout Fixes & Store Metadata

- **English as default international fallback**: Devices set to any language other than French or German now automatically fall back to **English (`en_US`)** via `localeResolutionCallback` in `main.dart` and formatter/l10n defaults.
- **Narrow-screen overflow fixes**: Wrapped the Home total wealth header and Security Detail price header in `Expanded` / `Flexible` + `FittedBox` so large balances never overflow on compact screens.
- **GitHub & F-Droid / Obtainium showcase**: Added high-DPI English dark-mode screenshots, Shields.io badges, 1-click **Obtainium** install link, full `fastlane/metadata/android` (EN / DE / FR) for F-Droid / IzzyOnDroid, and automated R8 `WorkDatabase_Impl` verification in `.github/workflows/release.yml`.

---

## v1.10.1 — IRR / TRI Curve in Charts (Home & Performance)

- **3-mode chart switcher on Home & Performance**: Switch in 1 tap between **`TTWROR %`**, **`IRR %`** (`TRI %` in French, `IZF %` in German), and **`Value (€)`**.
- **Time-series XIRR calculation**: Computes exact XIRR across up to 90 sampled points over the selected reporting period (matching the final period IRR exactly, with smooth damping over the first 14 days to prevent day-1 annualization spikes), complete with dedicated 1-finger tooltip and 2-finger range comparison.
- **Dynamic Home hero badge**: Switching the Home chart to `IRR %` automatically highlights the IRR badge in the top-right corner of the hero card.

---

## v1.10.0 — Complete 100% English / German / French Localization (592 ARB Keys)

- **End-to-end internationalization**: All 26 screens, widgets, dialogs, period selectors, charts, sync messages, local alerts, controllers, and the in-app updater are now fully translated into **English**, **German**, and **French** (`app_en.arb`, `app_de.arb`, `app_fr.arb` — 592 synchronized keys).
- **Zero mixed-language strings**: Removed all hardcoded French UI text across `lib/features/`, `lib/core/`, `lib/state/`, and `lib/data/`; localized period chips (`1Y` / `1J` / `1A`), transaction types (`Buy` / `Kauf` / `Achat`), number/date formats, and Drive/SAF/updater status messages.
- **Multilingual widget test coverage**: Added automated tests verifying English and German rendering across core screens with zero untranslated leaks.

---

## v1.9.1 — Persistent 1-Tap Custom Start Date & AES-256 + Protobuf Clarity

- **Saved custom chart start date**: The custom start date picked for the TTWROR / IRR chart (Home & Performance) is persisted across sessions in `SharedPreferences` and stays displayed in the period bar (`📅 YYYY-MM-DD`). Tap once to activate it immediately without reopening the calendar; tap again when active (or long-press anytime) to edit it.
- **Explicit encryption status in Settings**: The Security card clearly shows **`Encrypted with AES-256 + Protobuf`** vs. **`Encrypted with AES-256 (XML)`** vs. **`Unencrypted`**, with an `(active)` badge and **`AES-256 + Protobuf`** highlighted as the recommended modern format.

---

## v1.9.0 — Production Polish (Single-Isolate Analytics, Recurring WorkManager, WebDAV HEAD ETag, Fintech Security & i18n)

### Performance & Analytics
- **Zero double `Isolate.run` & zero cross-portfolio flash**: Unified `ref.listen` in `analytics_providers.dart` eliminates duplicate background computations on mutation, clears stale state immediately when switching portfolios, and reuses `StatementOfAssets` on period-only changes.

### Android WorkManager & Notifications
- **Automatic scheduling on launch, portfolio switch, and DCA CRUD** via `BackgroundAlertsScheduler`.
- **Dynamic multi-month DCA recurrence in Kotlin** (`startDate` + `intervalMonths`), **notification tap-to-open** (`PendingIntent`), **EN/DE/FR localized notifications**, **CoinGecko batching** (1 request per currency), `%20` Yahoo ticker encoding, and genuine `Result.retry()` on transient network errors (`IOException` / `429` / `5xx`).

### WebDAV Sync, SAF Storage & Fintech Security
- **WebDAV `PUT` without `ETag`**: Automatic `HEAD` fallback (`fetchEtag`) when servers reply `204 No Content` without an ETag, plus `clearWebdavEtag` to prevent false `HTTP 412` conflict loops.
- **Serialized SAF access**: `loadFromEntry` writes through `_enqueueWrite` (eliminating races with `saveClient`), and `saveClient` guards both `readSafUri` and `writeSafUri` in a unified `try/catch` so `hasUnsyncedChanges: true` is always recorded if the SAF provider is offline.
- **Hardened security**: Biometric re-authentication required before disabling biometric lock or removing AES-256 encryption; real regex PII/secret scrubber in `AppLogger.exportAnonymizedText()` (redacts URLs, emails, `/data/...` paths, `Authorization` headers, and ISINs).
- **Targeted R8 keep rules** (reflective constructors only, keeping full WorkManager/Room shrinking) and optional **FOSS / F-Droid build mode** (`-Pfoss=true --dart-define=FOSS_BUILD=true` removing `REQUEST_INSTALL_PACKAGES`, GitHub updater, and Google Drive).
- Added end-to-end controller, isolate, WebDAV, and scrubber integration tests (`v1_9_controller_and_security_test.dart`).

---

## v1.8.1 — Hotfix for Android Launch Crash (R8 / WorkManager RoomDatabase)

- **Fixed immediate crash on launch on Android (`Portfolio Pulse keeps stopping`)**: Under Android Gradle Plugin 9 (R8 Full Mode), the no-arg constructor of `androidx.work.impl.WorkDatabase_Impl` (introduced with `WorkManager` in `v1.8.0`) was stripped by R8 before `MainActivity` opened. Added explicit ProGuard/R8 keep rules in `android/app/proguard-rules.pro`.

---

## v1.8.0 — Production Grade (Isolate Analytics, Full Modularization, FR/EN/DE i18n & WorkManager)

### Critical Fixes
- **Fixed launch crash on German devices (`de_DE`)**: Initialized `initializeDateFormatting('de_DE')` in `main.dart` and added German localization (`app_de.arb`).
- **Android SAF `ESPIPE` safety & conflict hardening**: Isolated `channel.truncate(0)` / `fd.sync()` on non-seekable cloud descriptors (Drive/Nextcloud streaming), automatic `.bak` backup before external SAF reload, proper reset of `hasUnsyncedChanges` & `format` on reload, and reliable `hasUnsyncedChanges: true` persistence when offline.
- **Protobuf `LocalDateTime` vs. UTC `Instant`**: Strictly separated `PTransaction.date` (`LocalDateTime`) from `updatedAt` (`UTC Instant`) for byte-for-byte `client.proto` compliance.
- **Hardened WebDAV PROPFIND**: 10 MB streaming cap on XML responses, explicit error on HTTP `30x` redirects with stream draining, and URI filename normalization/encoding.

### Architecture, Performance & Features
- **Asynchronous analytics via `Isolate.run`**: `statementOfAssetsProvider` and `performanceReportProvider` run off the UI thread while preserving the previous value during recalculation (zero jank, zero flicker).
- **Full modularization of all remaining large files**: Split `portfolio_xml_codec.dart`, `portfolio_protobuf_codec.dart`, `portfolio_providers.dart`, `dashboard_screen.dart`, and `settings_and_sync_screen.dart` into focused modules.
- **Background Android `WorkManager`** (`PortfolioPulseBackgroundWorker.kt`): Periodic 6-hour checks (network + non-low battery constraints) for price alerts and DCA reminders with 12-hour anti-spam cooldown.
- **Supply chain & code quality**: SHA-pinned GitHub Actions in `ci.yml` and `release.yml`, `strict-inference: true` + `cancel_subscriptions: true` in `analysis_options.yaml`, and disk/isolate integration tests (`v1_8_integration_test.dart`).

---

## v1.7.0 — Zero-Corruption Protobuf/SAF/WebDAV/Drive, Modularization & Strict Dart Lints

- **Protobuf (`PPPBV1`) integrity**: Fixed `-1 day` timezone shift west of UTC (`LocalDateTime`), full multi-currency `CASH_TRANSFER` encoding/decoding via `GROSS_VALUE`, 10-byte varint cap, and unknown-field preservation on `TransactionUnit`, `SecurityEvent`, `LatestSecurityPrice`, and `ClassificationAssignment`.
- **Hardened SAF, Drive & WebDAV**: SHA-256 conflict detection before SAF writes, SAF rewrite on `restoreBackup`, `"wt"` → `ParcelFileDescriptor("w")` fallback, 100 MB JVM streaming cap, in-place Google Drive conflict resolution with AES-256 support, and end-to-end WebDAV ETag `412` conflict handling with socket draining.
- **Analytics & quality**: Fixed standalone cash account envelope filter (`buy`/`sell` converted to `removal`/`deposit`), split `portfolio_analytics.dart` into 8 focused modules, disposed all dialog `TextEditingController`s, added anonymized local diagnostics log (`AppLogger`), enabled strict Dart lints, and enforced release keystore presence on CI tags.

---

## v1.6.0 — Consolidation (Zero-OAuth Android SAF, Edit Integrity, FX/Transfer Math & Security)

- **Android Storage Access Framework (SAF)**: Open and save `.portfolio` files directly in-place with Syncthing, Nextcloud Files, Proton Drive, OneDrive, or Google Drive without OAuth tokens.
- **Lossless transaction editing**: Preserves `source`, `preservedProtobufFields`, and `GROSS_VALUE` forex units; fixes cross-account/cross-portfolio moves and adds `FEES_REFUND`, `TAX_REFUND`, and `INTEREST_CHARGE` editing + read-only guard on paired transfers.
- **Financial accuracy**: Fixed cash transfer scoping in envelope filter, `TransactionUnit.exchangeRate` direction, FX cache invalidation, `totalGainRatio` after partial sales, zero-weight taxonomy root handling, and `< 30 day` TTWROR annualization guard.
- **Security & networking**: WebDAV `followRedirects = false`, APK filename sanitization, 100 MB Drive download cap, CoinGecko batching in 1 HTTP call, `Security.upsertPricesBatch`, separated `ci.yml` / `release.yml`, plus `SECURITY.md` and `CONTRIBUTING.md`.

---

## v1.5.0 — Protobuf Integrity, FX/TTWROR Math, Fail-Closed Biometrics & Isolates

- **100% lossless Protobuf (`PPPBV1`) round-trip**: Deduplicated `portfolioTransfer` encoding, `TransactionUnit.exchangeRate` (`PDecimalValue`), binary unknown-field preservation across all sub-objects, and bounds-checked `_ProtoReader.skipField`.
- **Serialized atomic disk writes**: Per-portfolio write queue, UUID `.tmp` files, and single-backup Quick DCA writes.
- **Financial precision**: Separate same-day `dayInflows`/`dayOutflows` TTWROR, embedded transaction FX rates, visible fallback-FX warning banner on Home, `STOCK_SPLIT` markers on security price charts, and $O(D \log T + T \log T)$ dividend forecasting.
- **Security & performance**: Strictly fail-closed biometric lock, background Isolate for Android widget computation, and clean native `bgExecutor` shutdown.

---

## v1.4.0 — Critical Audit Fixes (100% Open Source License, TTWROR/Volatility Math, Security & 250x Speedup)

- **100% Open Source (MIT / Apache-2.0)**: Replaced proprietary `syncfusion_flutter_pdf` with **Apache PDFBox-Android** + pure-Dart fallback.
- **Desktop compatibility**: Preserved unknown Protobuf sections & `STOCK_SPLIT` events; moved FX cache out of XML into `fx_rates_cache.json`.
- **Financial math fixes**: Fixed DCA-day TTWROR denominator (`prevWealth + inflow`), excluded flat 0% weekends from annualized volatility/Sharpe/Sortino, deterministic FIFO same-day buy-before-sell ordering, and fee/tax refund accounting.
- **Security & performance**: Anti-SSRF WebDAV redirect validation, fail-closed streaming SHA-256 GitHub updater, streaming 100 MB Anti-Zip-Bomb cap, Android 13+ `POST_NOTIFICATIONS` permission, $O(\log P)$ binary search on historical prices & FX rates, `Isolate.run` crypto/codec offloading, and parallel quote fetching.

---

## v1.3.0 — Feature Mega-Update

- Envelope filter on Home, 1-tap multi-portfolio switcher, global instant search, FIFO average-cost & buy/sell markers on security charts, buy-only DCA rebalancing, 2-tap Quick DCA, 3-scenario FIRE & compound interest simulator, 12-month dividend forecast calendar, 2-finger chart range comparison, auto-sync on launch with conflict banner, rotating local snapshots with 1-tap restore, shake-to-toggle discreet mode, Android sparkline widget, and expanded broker PDF importer.

---

## v1.2.0 – v1.2.4 — Home Redesign, Renaming & Crypto Donations

- Featured TTWROR chart + custom start date picker + Risk-Based Assets breakdown (24h & total gain, shares, value) on Home; `.portfolio` file renaming; streamlined 4-tab navigation; and Crypto Donations page (BTC, ETH, XMR).

---

## v1.1.0 – v1.1.4 — Desktop-Grade Security, Protobuf & In-App Updater

- Native **AES-256** encryption compatible with Portfolio Performance Desktop, hardware Keystore vault, `FLAG_SECURE` + privacy veil + inactivity auto-lock, Protobuf (`PPPBV1`) support, broker PDF importer, benchmark overlays, WebDAV sync, Android widget, local price alerts, Risk/Sharpe/Sortino/Correlation screen, XStream `ID_REFERENCES` support, DST calendar-day chart fix, and SHA-256 verified in-app GitHub Releases updater.

---

## v1.0.0 — Initial Release

- Native `.portfolio` XStream XML & ZIP engine, full financial analytics (FIFO, TTWROR, IRR, Heatmap, Dividends, Taxonomies & Rebalancing), full CRUD editing, Yahoo Finance / CoinGecko live quotes, Google Drive sync, and biometric lock.
