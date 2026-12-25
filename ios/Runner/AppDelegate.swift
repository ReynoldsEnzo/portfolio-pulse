import Flutter
import UIKit

/// Manages native iOS app-switcher and screen-capture privacy protection so sensitive
/// financial balances are veiled synchronously before iOS takes a background snapshot
/// or while screen recording / AirPlay mirroring is active.
final class PrivacyOverlayManager {
  static let shared = PrivacyOverlayManager()

  private static let defaultsKey = "portfolio_pulse_privacy_protection_enabled"
  private static let overlayTag = 0x5050564C // "PPVL"

  private init() {}

  var isEnabled: Bool {
    if UserDefaults.standard.object(forKey: Self.defaultsKey) == nil {
      return true
    }
    return UserDefaults.standard.bool(forKey: Self.defaultsKey)
  }

  func setEnabled(_ enabled: Bool) {
    UserDefaults.standard.set(enabled, forKey: Self.defaultsKey)
    DispatchQueue.main.async {
      for scene in UIApplication.shared.connectedScenes {
        guard let windowScene = scene as? UIWindowScene else { continue }
        for window in windowScene.windows {
          if !enabled {
            self.removeOverlay(from: window)
          } else if windowScene.activationState != .foregroundActive || windowScene.screen.isCaptured {
            self.showOverlay(on: window)
          } else {
            self.removeOverlay(from: window)
          }
        }
      }
    }
  }

  func showOverlay(on window: UIWindow?) {
    guard isEnabled, let window else { return }
    let attach = {
      if let existing = window.viewWithTag(Self.overlayTag) {
        existing.frame = window.bounds
        window.bringSubviewToFront(existing)
        return
      }
      let overlay = self.buildOverlayView(frame: window.bounds)
      window.addSubview(overlay)
      window.bringSubviewToFront(overlay)
      window.layoutIfNeeded()
    }
    if Thread.isMainThread {
      attach()
    } else {
      DispatchQueue.main.sync(execute: attach)
    }
  }

  func hideOverlay(on window: UIWindow?) {
    guard let window else { return }
    let detach = {
      if self.isEnabled && (window.windowScene?.screen.isCaptured ?? window.screen.isCaptured) {
        self.showOverlay(on: window)
        return
      }
      self.removeOverlay(from: window)
    }
    if Thread.isMainThread {
      detach()
    } else {
      DispatchQueue.main.async(execute: detach)
    }
  }

  func updateForScreenCapture(window: UIWindow?) {
    guard let window else { return }
    let update = {
      let captured = window.windowScene?.screen.isCaptured ?? window.screen.isCaptured
      if self.isEnabled && captured {
        self.showOverlay(on: window)
      } else if window.windowScene?.activationState == .foregroundActive {
        self.removeOverlay(from: window)
      }
    }
    if Thread.isMainThread {
      update()
    } else {
      DispatchQueue.main.async(execute: update)
    }
  }

  func showOverlayOnAllScenes() {
    for scene in UIApplication.shared.connectedScenes {
      guard let windowScene = scene as? UIWindowScene else { continue }
      for window in windowScene.windows {
        showOverlay(on: window)
      }
    }
  }

  func hideOverlayOnAllScenes() {
    for scene in UIApplication.shared.connectedScenes {
      guard let windowScene = scene as? UIWindowScene else { continue }
      for window in windowScene.windows {
        hideOverlay(on: window)
      }
    }
  }

  private func removeOverlay(from window: UIWindow) {
    window.viewWithTag(Self.overlayTag)?.removeFromSuperview()
  }

  private func buildOverlayView(frame: CGRect) -> UIView {
    let container = UIView(frame: frame)
    container.tag = Self.overlayTag
    container.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    // Matches AppColors.darkBg (#0B1120) — fully opaque so zero financial digits bleed through snapshots.
    container.backgroundColor = UIColor(red: 11.0 / 255.0, green: 17.0 / 255.0, blue: 32.0 / 255.0, alpha: 1.0)
    container.isAccessibilityElement = true
    container.accessibilityViewIsModal = true
    container.accessibilityLabel = "Portfolio Pulse"

    let stack = UIStackView()
    stack.axis = .vertical
    stack.alignment = .center
    stack.spacing = 12
    stack.translatesAutoresizingMaskIntoConstraints = false

    let iconConfig = UIImage.SymbolConfiguration(pointSize: 48, weight: .semibold)
    let iconView = UIImageView(image: UIImage(systemName: "lock.shield.fill", withConfiguration: iconConfig))
    iconView.tintColor = UIColor(red: 99.0 / 255.0, green: 102.0 / 255.0, blue: 241.0 / 255.0, alpha: 1.0)

    let titleLabel = UILabel()
    titleLabel.text = "Portfolio Pulse"
    titleLabel.textColor = .white
    titleLabel.font = UIFont.systemFont(ofSize: 20, weight: .heavy)

    stack.addArrangedSubview(iconView)
    stack.addArrangedSubview(titleLabel)
    container.addSubview(stack)

    NSLayoutConstraint.activate([
      stack.centerXAnchor.constraint(equalTo: container.centerXAnchor),
      stack.centerYAnchor.constraint(equalTo: container.centerYAnchor),
    ])

    return container
  }
}

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private static let nativeChannelName = "com.portfoliopulse/native"

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    excludePortfolioStorageRootFromBackup()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  override func applicationWillResignActive(_ application: UIApplication) {
    PrivacyOverlayManager.shared.showOverlayOnAllScenes()
    super.applicationWillResignActive(application)
  }

  override func applicationDidBecomeActive(_ application: UIApplication) {
    super.applicationDidBecomeActive(application)
    PrivacyOverlayManager.shared.hideOverlayOnAllScenes()
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let channel = FlutterMethodChannel(
      name: Self.nativeChannelName,
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "setFlagSecure":
        guard let args = call.arguments as? [String: Any],
              let enabled = args["enabled"] as? Bool else {
          result(FlutterError(code: "INVALID_ARGS", message: "Missing enabled flag", details: nil))
          return
        }
        PrivacyOverlayManager.shared.setEnabled(enabled)
        result(true)
      case "isGoogleSignInConfigured":
        result(self?.isGoogleSignInConfigured() ?? false)
      case "excludeFromBackup":
        guard let args = call.arguments as? [String: Any],
              let path = args["path"] as? String,
              !path.isEmpty else {
          result(FlutterError(code: "INVALID_ARGS", message: "Missing path", details: nil))
          return
        }
        let excluded = (args["excluded"] as? Bool) ?? true
        do {
          try self?.setExcludedFromBackup(path: path, excluded: excluded)
          result(true)
        } catch {
          result(
            FlutterError(
              code: "BACKUP_EXCLUSION_FAILED",
              message: error.localizedDescription,
              details: nil
            )
          )
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  /// Proactively applies `NSURLIsExcludedFromBackupKey` to `<Documents>/portfolio_pulse`
  /// on launch so existing `.portfolio` files, backups, and caches are excluded from iCloud Backup.
  private func excludePortfolioStorageRootFromBackup() {
    guard let docsUrl = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
      return
    }
    let storageRoot = docsUrl.appendingPathComponent("portfolio_pulse", isDirectory: true)
    if FileManager.default.fileExists(atPath: storageRoot.path) {
      try? setExcludedFromBackup(path: storageRoot.path, excluded: true)
    }
  }

  private func setExcludedFromBackup(path: String, excluded: Bool) throws {
    var url = URL(fileURLWithPath: path)
    var values = URLResourceValues()
    values.isExcludedFromBackup = excluded
    try url.setResourceValues(values)
  }

  /// Verifies that both `GIDClientID` and a matching reversed client ID scheme in
  /// `CFBundleURLTypes` are genuinely configured in `Info.plist` before Dart ever
  /// invokes `GIDSignIn`, preventing a fatal uncaught Objective-C `NSException`.
  private func isGoogleSignInConfigured() -> Bool {
    guard let rawClientId = Bundle.main.object(forInfoDictionaryKey: "GIDClientID") as? String else {
      return false
    }
    let clientId = rawClientId.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !clientId.isEmpty,
          !clientId.contains("$("),
          clientId.hasSuffix(".apps.googleusercontent.com") else {
      return false
    }
    let prefix = String(clientId.dropLast(".apps.googleusercontent.com".count))
    guard !prefix.isEmpty else { return false }
    let expectedScheme = "com.googleusercontent.apps.\(prefix)"

    guard let urlTypes = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] else {
      return false
    }
    for entry in urlTypes {
      if let schemes = entry["CFBundleURLSchemes"] as? [String],
         schemes.contains(expectedScheme) {
        return true
      }
    }
    return false
  }
}
