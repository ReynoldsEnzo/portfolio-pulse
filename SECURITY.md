# Security Policy

## Local-First Architecture

Portfolio Pulse is designed to keep all portfolio data on your device:

- `.portfolio` files can be encrypted with **AES-256** (byte-for-byte compatible with Portfolio Performance Desktop).
- Passwords and WebDAV credentials are stored in hardware-backed Android Keystore / iOS Keychain (`flutter_secure_storage`).
- Android cloud backups are disabled (`allowBackup="false"`), cleartext HTTP is disabled (`usesCleartextTraffic="false"`), and `FLAG_SECURE` + background privacy veil protect balances from screenshots and the app switcher.
- **Android Storage Access Framework (SAF)** lets you open and save `.portfolio` files directly in-place (Syncthing, Nextcloud Files, Proton Drive, Google Drive app) without granting any OAuth token to the app.

## Reporting a Vulnerability

Please **do not** open a public issue for security vulnerabilities. Instead, report it privately via GitHub Security Advisories on this repository so it can be verified and patched before public disclosure.

> **Reminder**: As stated in `README.md`, this app is AI-assisted open-source software provided *as-is* under the MIT license. Always keep an independent backup of your original `.portfolio` file.
