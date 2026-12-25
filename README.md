<div align="center">

# Portfolio Pulse

**Open-source, local-first mobile companion for [Portfolio Performance](https://www.portfolio-performance.info/) (`.portfolio`)**

[![Latest Release](https://img.shields.io/github/v/release/ReynoldsEnzo/portfolio-pulse?style=for-the-badge&color=6366F1)](https://github.com/ReynoldsEnzo/portfolio-pulse/releases/latest)
[![CI](https://img.shields.io/github/actions/workflow/status/ReynoldsEnzo/portfolio-pulse/ci.yml?style=for-the-badge&label=CI)](https://github.com/ReynoldsEnzo/portfolio-pulse/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/github/license/ReynoldsEnzo/portfolio-pulse?style=for-the-badge&color=10B981)](LICENSE)
[![Downloads](https://img.shields.io/github/downloads/ReynoldsEnzo/portfolio-pulse/total?style=for-the-badge&color=06B6D4)](https://github.com/ReynoldsEnzo/portfolio-pulse/releases)

<br/>

[![Get it on Obtainium](https://img.shields.io/badge/Get_it_on-Obtainium-8B5CF6?style=for-the-badge&logo=android&logoColor=white)](https://apps.obtainium.imranr.dev/redirect?r=obtainium://add/https://github.com/ReynoldsEnzo/portfolio-pulse)
[![Download Latest APK](https://img.shields.io/badge/Download-Latest_APK-10B981?style=for-the-badge&logo=github&logoColor=white)](https://github.com/ReynoldsEnzo/portfolio-pulse/releases/latest)

</div>

---

> [!WARNING]
> **Disclaimer — AI "Vibe-Coded" Software**
>
> This application was **entirely vibe-coded with AI assistance**. Even though it is designed to run **100% locally on your device** (no third-party backend servers), **no guarantees are made** regarding security, privacy, or financial calculation accuracy — you can never be 100% certain with AI-generated code.
>
> **Use at your own risk**, always keep an independent backup of your original `.portfolio` file, and feel free to audit the source code before loading sensitive financial data.

---

## Screenshots

<p align="center">
  <img src="docs/screenshots/01_home.png" width="23%" alt="Home Dashboard — TTWROR, IRR, Value & Risk Assets" />
  <img src="docs/screenshots/02_performance.png" width="23%" alt="Performance Analytics & Monthly Returns Heatmap" />
  <img src="docs/screenshots/03_security_detail.png" width="23%" alt="Security Detail — FIFO Avg Cost & Buy Markers" />
  <img src="docs/screenshots/04_taxonomies.png" width="23%" alt="Taxonomies & Buy-Only DCA Rebalancing" />
</p>

An open-source (MIT / Apache-2.0) **Flutter** mobile companion (Android-first; Linux / iOS UI compatible without Android-specific native integrations) to **read, analyze, and edit** native `.portfolio` files (plain XML, ZIP, binary Protobuf `PPPBV1`, and **AES-256** encrypted) from [Portfolio Performance](https://www.portfolio-performance.info/), featuring **Android SAF**, **WebDAV / Nextcloud**, and **Google Drive** sync, biometric lock, full **English / German / French** localization, and a modern Fintech UI.

---

## Key Features

- **Lossless Bidirectional `.portfolio` Compatibility**
  - Reads and writes **XML / ZIP** (XStream `ID_REFERENCES` & relative XPath references, exact `10²`/`10⁸` integer scaling, `crossEntry`, `units`, and preserved desktop sections such as dashboards, settings, and properties).
  - Full **binary Protobuf (`PPPBV1`)** support, both plain and **AES-256** encrypted (fast, compact, recommended format).
- **Security & Privacy (Local-First)**
  - **AES-256 encryption** (PBKDF2-HMAC-SHA1, 65,536 iterations) byte-for-byte compatible with Portfolio Performance Desktop — supports both **AES-256 + Protobuf** (recommended) and **AES-256 (XML)**.
  - **Biometric lock** (fingerprint / Face ID / device credentials) with strict biometric-only option, configurable inactivity auto-lock, and re-authentication required before disabling biometrics or removing encryption.
  - **Screenshot & app-switcher protection** (`FLAG_SECURE` + background privacy veil) and **1-tap / shake-to-toggle Discreet Mode** (hides amounts while keeping percentages visible).
  - **Automatic rotating `.bak` snapshots** (last 5 versions) before every write, with 1-tap local restore.
  - Hardware-backed credential storage (**Android Keystore / iOS Keychain**), `allowBackup="false"`, and `usesCleartextTraffic="false"`.
- **Full Financial Analytics (Desktop Parity)**
  - **Dashboard**: Total wealth, interactive **TTWROR %**, **IRR %**, and **Wealth vs. Invested** charts (with 1-finger scrub and 2-finger date-range comparison), period selector (`1M` to `Max` + **persistent 1-tap custom start date**), envelope filter (by portfolio or cash account), and risk-asset breakdown (24h & total gain, shares, unit quote, weight).
  - **Statement of Assets (FIFO)**: Detailed positions, FIFO average cost basis, unrealized & realized gains, allocation chart, and multi-currency cash accounts.
  - **Performance & Risk**: Cumulative & annualized **TTWROR**, **IRR** evolution curve, benchmark overlays with **Alpha**, **Monthly Returns Heatmap**, annualized volatility, Max Drawdown, **Sharpe & Sortino ratios**, asset correlation matrix, FX exposure, and cumulative fees & taxes.
  - **Dividends & Income**: Monthly/yearly charts, **12-month dividend forecast calendar**, and **Yield on Cost (YoC)** per security.
  - **Taxonomies & Rebalancing**: Actual vs. target allocation, classic buy/sell rebalancing, and **buy-only DCA rebalancing** (for tax-advantaged accounts).
  - **FIRE & Compound Interest Simulator**: 3-scenario projection pre-filled from your real wealth and monthly savings.
- **Full Editing, Live Quotes & Automation**
  - Full CRUD for transactions (Buys, Sells, Deliveries, Dividends, Deposits, Withdrawals, Interest, Fees, Taxes, Refunds, Account Transfers), securities, accounts, portfolios, watchlists, taxonomies, and savings plans (**2-tap Quick DCA**).
  - **Broker PDF Statement Importer** (Apache PDFBox-Android, 100% open-source): parses order & dividend PDFs from Interactive Brokers, Trade Republic, Degiro, Saxo, Scalable Capital, BoursoBank, Fortuneo, Bourse Direct, and more.
  - Live quotes via **Yahoo Finance** & **CoinGecko** (+ live FX rates and manual entry).
  - **Background price alerts & DCA reminders** via Android `WorkManager` (100% local, zero third-party notification servers) + native **Android home-screen sparkline widget**.
- **Flexible PC ↔ Mobile Sync**
  - **Android Storage Access Framework (SAF)** *(no OAuth required)*: open and edit your `.portfolio` file directly in-place through Syncthing, Nextcloud Files, Proton Drive, OneDrive, or Google Drive with SHA-256 conflict detection.
  - **WebDAV / Nextcloud / kDrive**: HTTPS-only sync with HTTP `412` ETag conflict detection and anti-SSRF redirect blocking.
  - **Google Drive**: offline cache, auto-sync on launch, MD5 conflict detection, and multi-portfolio support.
- **Multilingual**: Complete **English**, **German**, and **French** UI (`Auto` follows your device language, defaulting to English for other locales).

---

## Install on Android

### Option 1 — Obtainium (Automatic Updates, Recommended)
Tap the [**Get it on Obtainium**](https://apps.obtainium.imranr.dev/redirect?r=obtainium://add/https://github.com/ReynoldsEnzo/portfolio-pulse) button above (or paste `https://github.com/ReynoldsEnzo/portfolio-pulse` in [Obtainium](https://github.com/ImranR98/Obtainium)) to install and track GitHub Releases automatically.

### Option 2 — Direct APK Download
Download the latest APK from [**GitHub Releases**](https://github.com/ReynoldsEnzo/portfolio-pulse/releases/latest):
- **`portfolio-pulse-vX.Y.Z-arm64-v8a.apk`** — recommended for almost all modern Android phones (smallest download).
- **`portfolio-pulse-vX.Y.Z-universal.apk`** — works on any Android ABI.

All release APKs include `SHA256SUMS.txt`, verified automatically (fail-closed) by the built-in GitHub updater in **Settings → Updates (GitHub)**.

### F-Droid / IzzyOnDroid Readiness
Portfolio Pulse includes full [`fastlane/metadata/android`](fastlane/metadata/android) store metadata (EN/DE/FR + screenshots) and a **100% Google-free FOSS build** (`pubspec_overrides.foss.yaml` + `--dart-define=FOSS_BUILD=true`, with Gradle `-Pfoss=true` also supported directly) that drops `google_sign_in` (`play-services-auth`) and `googleapis` from pub/Gradle resolution entirely, strips the in-app updater and `REQUEST_INSTALL_PACKAGES`, and fails the Gradle build if any Google Play Services artifact leaks into the classpath.

---

## Local Development & Build

```bash
flutter pub get
flutter gen-l10n
flutter analyze
flutter test

# Build release Android APK (obfuscated)
flutter build apk --release \
  --dart-define=GITHUB_REPO_OWNER=ReynoldsEnzo \
  --obfuscate --split-debug-info=build/app/outputs/symbols

# Optional FOSS / F-Droid build (100% Google-free: drops google_sign_in/googleapis, self-updater & REQUEST_INSTALL_PACKAGES)
cp pubspec_overrides.foss.yaml pubspec_overrides.yaml
flutter pub get
flutter build apk --release \
  --dart-define=FOSS_BUILD=true \
  --obfuscate --split-debug-info=build/app/outputs/symbols
# (Gradle automatically detects `FOSS_BUILD=true` from `--dart-define`; for direct Gradle
#  tasks such as `./gradlew -Pfoss=true verifyFossDependencies` or an explicitly unsigned
#  F-Droid build via `./gradlew -Pfoss=true -PallowUnsignedRelease=true assembleRelease`,
#  pass `-Pfoss=true` directly to Gradle. Remove pubspec_overrides.yaml and re-run
#  `flutter pub get` to return to standard builds.)

# Run on Linux desktop
flutter run -d linux
```

See [CONTRIBUTING.md](CONTRIBUTING.md) for contribution guidelines, [SECURITY.md](SECURITY.md) for the security model, and [docs/GOOGLE_DRIVE_SETUP.md](docs/GOOGLE_DRIVE_SETUP.md) if you want to configure your own free Google Cloud OAuth Client ID for Google Drive sync.

---

## Automated GitHub Releases

The [`.github/workflows/release.yml`](.github/workflows/release.yml) workflow automatically runs `flutter analyze`, `flutter test`, builds obfuscated universal + split-per-ABI APKs with `SHA256SUMS.txt`, verifies R8 WorkManager rules, and publishes a GitHub Release whenever a `v*` tag is pushed:

```bash
git push origin main
git push origin v1.10.4
```

> **Release Signing Keystore (Required for release builds)**: Configure `android/key.properties` locally (using [`scripts/generate_release_keystore.sh`](scripts/generate_release_keystore.sh)) or the repository secrets `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_PASSWORD`, and `ANDROID_KEY_ALIAS` in CI. Both CI and Gradle intentionally fail release builds when signing credentials are missing instead of falling back to debug signing (pass `-PallowUnsignedRelease=true` only for explicitly unsigned F-Droid builds).

---

## Support the Project (Donations)

If you find this free, ad-free, open-source app useful:

- **Bitcoin (BTC)**: `bc1qtxk6pn6qwtlek0uzqqlud82hljua7g5kek3cax`
- **Ethereum (ETH)**: `0x1920Ed0CB04A810A042414299045296122af4d8F`
- **Monero (XMR)**: `85aufVs1qm9Lq9xnvJDByxYoNT7Kin9TN4xmE66A58aMPPfmeKD9cAxSECwnYnHgk25jGCnBrdEDYBjBcJxgnzrkMb29HSc`

---

## License

Released under the [MIT License](LICENSE). All dependencies are 100% open-source (MIT / BSD / Apache-2.0).
