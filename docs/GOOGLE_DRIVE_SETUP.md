# Google Drive Sync Setup

> [!TIP]
> **Want sync without Google Cloud or OAuth?**
> On Android, you can use **Settings → Open via Android SAF** to link a `.portfolio` file directly in-place via **Syncthing**, **Nextcloud Files**, **Proton Drive**, **OneDrive**, or the **Google Drive** app — with zero OAuth setup. You can also use **WebDAV (HTTPS)** directly inside Portfolio Pulse.

Portfolio Pulse communicates directly with the **Google Drive API v3** from your device (no third-party backend server — your `.portfolio` files stay strictly between your device and your Google Drive).

## Free Setup in Google Cloud Console (~5 minutes)

1. Go to the [Google Cloud Console](https://console.cloud.google.com/) and create a new project (e.g., `Portfolio Pulse`).
2. Under **APIs & Services → Library**, search for and enable **Google Drive API**.
3. Under **APIs & Services → OAuth consent screen**:
   - Choose **External**, then fill in the app name and your contact email.
   - Add the scope: `https://www.googleapis.com/auth/drive`.
   - Under **Test users**, add your own Google account email (required while the app is in Testing mode; completely free).
4. Under **APIs & Services → Credentials → Create Credentials → OAuth client ID**:
   - **For Android**:
     - Application type: **Android**
     - Package name: `com.portfoliopulse.portfolio_pulse`
     - SHA-1 signing certificate fingerprint (from your debug or release keystore):
       ```bash
       keytool -list -v -keystore ~/.android/debug.keystore -alias androiddebugkey -storepass android -keypass android
       ```
   - **For iOS**:
     - Application type: **iOS**
     - Bundle ID: `com.portfoliopulse.portfolioPulse`
     - Download the `.plist` file and add `CFBundleURLTypes` with `REVERSED_CLIENT_ID` to `ios/Runner/Info.plist`.

## How PC ↔ Mobile Sync Works

1. On your PC, keep your `.portfolio` file inside a folder synced with **Google Drive for Desktop** (encrypting it with **AES-256 + Protobuf** is strongly recommended).
2. On your phone, open **More → Settings → Google Drive Sync → Sign in → Open from Drive** and select your `.portfolio` file.
3. Whenever you edit on mobile:
   - A local `.bak` backup (5 rotating snapshots) is automatically created before writing.
   - Tap **Sync** to upload your changes back to Google Drive.
   - If the file was also modified on your PC in the meantime, Portfolio Pulse detects the conflict via **MD5 checksum** and lets you **Keep PC Version (Drive)**, **Overwrite with Mobile**, or **Save as Drive Copy**.
