import Flutter
import UIKit

/// Full-screen opaque privacy veil view controller rendered inside a dedicated
/// high-Z-order [UIWindow] per [UIWindowScene].
private final class PrivacyOverlayViewController: UIViewController {
  override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

  override func viewDidLoad() {
    super.viewDidLoad()
    // Matches AppColors.darkBg (#0B1120) — fully opaque so zero financial digits bleed through snapshots.
    view.backgroundColor = UIColor(red: 11.0 / 255.0, green: 17.0 / 255.0, blue: 32.0 / 255.0, alpha: 1.0)
    view.isAccessibilityElement = true
    view.accessibilityViewIsModal = true
    view.accessibilityLabel = "Portfolio Pulse"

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
    view.addSubview(stack)

    NSLayoutConstraint.activate([
      stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
      stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
    ])
  }
}

/// Manages native iOS app-switcher and screen-capture privacy protection so sensitive
/// financial balances are veiled synchronously before iOS takes a background snapshot
/// or while screen recording / AirPlay mirroring is active across all connected scenes.
///
/// Uses a dedicated high-Z-order [UIWindow] (`.alert + 1`) per [UIWindowScene] so sheets,
/// alerts, keyboards, and secondary scenes cannot render above the privacy veil.
final class PrivacyOverlayManager {
  static let shared = PrivacyOverlayManager()

  private static let defaultsKey = "portfolio_pulse_privacy_protection_enabled"
  private static let flutterScreenshotProtectionKey = "flutter.app_screenshot_protection"
  private static let flutterBiometricLockKey = "flutter.app_biometric_lock"

  private var overlayWindows: [ObjectIdentifier: UIWindow] = [:]

  private init() {
    _ = NotificationCenter.default.addObserver(
      forName: UIScene.didDisconnectNotification,
      object: nil,
      queue: .main
    ) { [weak self] notification in
      if let scene = notification.object as? UIScene {
        self?.removeOverlay(for: scene)
      }
    }
  }

  /// Whether the user's iOS privacy shield toggle (app-switcher veil + screen-recording shield)
  /// is enabled. Defaults fail-closed to `true` before any explicit preference is persisted.
  var isEnabled: Bool {
    if UserDefaults.standard.object(forKey: Self.defaultsKey) != nil {
      return UserDefaults.standard.bool(forKey: Self.defaultsKey)
    }
    if UserDefaults.standard.object(forKey: Self.flutterScreenshotProtectionKey) != nil {
      return UserDefaults.standard.bool(forKey: Self.flutterScreenshotProtectionKey)
    }
    return true
  }

  /// Whether biometric app lock is enabled (synced via Flutter SharedPreferences in UserDefaults).
  var isBiometricLockEnabled: Bool {
    UserDefaults.standard.bool(forKey: Self.flutterBiometricLockKey)
  }

  /// App-switcher privacy veil MUST activate whenever biometric lock is enabled,
  /// even if the capture/screenshot protection toggle is turned OFF.
  var shouldVeilAppSwitcher: Bool {
    isEnabled || isBiometricLockEnabled
  }

  /// Screen-recording / AirPlay capture shield follows the privacy shield toggle.
  var shouldShieldScreenCapture: Bool {
    isEnabled
  }

  func setEnabled(_ enabled: Bool) {
    UserDefaults.standard.set(enabled, forKey: Self.defaultsKey)
    refreshAllScenes(sync: false)
  }

  func setBiometricLockEnabled(_ enabled: Bool) {
    UserDefaults.standard.set(enabled, forKey: Self.flutterBiometricLockKey)
    refreshAllScenes(sync: false)
  }

  func showOverlay(on window: UIWindow?) {
    guard shouldVeilAppSwitcher else { return }
    runOnMain(sync: true) {
      if let windowScene = window?.windowScene {
        self.presentOverlayWindow(for: windowScene)
      } else {
        for scene in UIApplication.shared.connectedScenes {
          guard let windowScene = scene as? UIWindowScene else { continue }
          self.presentOverlayWindow(for: windowScene)
        }
      }
    }
  }

  func showOverlay(for scene: UIWindowScene) {
    guard shouldVeilAppSwitcher else { return }
    runOnMain(sync: true) {
      self.presentOverlayWindow(for: scene)
    }
  }

  func hideOverlay(on window: UIWindow?) {
    runOnMain(sync: false) {
      if let windowScene = window?.windowScene {
        self.reconcileOverlay(for: windowScene)
      } else {
        self.reconcileAllConnectedScenes()
      }
    }
  }

  func hideOverlay(for scene: UIWindowScene) {
    runOnMain(sync: false) {
      self.reconcileOverlay(for: scene)
    }
  }

  func updateForScreenCapture(window: UIWindow?) {
    runOnMain(sync: false) {
      if let windowScene = window?.windowScene {
        self.reconcileOverlay(for: windowScene)
      } else {
        self.reconcileAllConnectedScenes()
      }
    }
  }

  func updateForScreenCaptureOnAllScenes() {
    refreshAllScenes(sync: false)
  }

  func showOverlayOnAllScenes() {
    guard shouldVeilAppSwitcher else { return }
    runOnMain(sync: true) {
      for scene in UIApplication.shared.connectedScenes {
        guard let windowScene = scene as? UIWindowScene else { continue }
        self.presentOverlayWindow(for: windowScene)
      }
    }
  }

  func hideOverlayOnAllScenes() {
    refreshAllScenes(sync: false)
  }

  func removeOverlay(for scene: UIScene) {
    guard let windowScene = scene as? UIWindowScene else { return }
    runOnMain(sync: false) {
      self.dismissOverlayWindow(for: windowScene)
    }
  }

  private func refreshAllScenes(sync: Bool) {
    runOnMain(sync: sync) {
      self.reconcileAllConnectedScenes()
    }
  }

  private func reconcileAllConnectedScenes() {
    let connectedKeys = Set(
      UIApplication.shared.connectedScenes
        .compactMap { $0 as? UIWindowScene }
        .map { ObjectIdentifier($0) }
    )
    // Prune any disconnected scene overlay windows (e.g. non-SceneDelegate external displays).
    for staleKey in overlayWindows.keys where !connectedKeys.contains(staleKey) {
      if let staleWindow = overlayWindows.removeValue(forKey: staleKey) {
        staleWindow.isHidden = true
        staleWindow.rootViewController = nil
      }
    }
    for scene in UIApplication.shared.connectedScenes {
      guard let windowScene = scene as? UIWindowScene else { continue }
      reconcileOverlay(for: windowScene)
    }
  }

  private func reconcileOverlay(for windowScene: UIWindowScene) {
    let captured = isAnyScreenCaptured(in: windowScene)
    let isInactiveOrBackground = windowScene.activationState != .foregroundActive
    let mustShow = (shouldShieldScreenCapture && captured) ||
      (shouldVeilAppSwitcher && isInactiveOrBackground)
    if mustShow {
      presentOverlayWindow(for: windowScene)
    } else {
      dismissOverlayWindow(for: windowScene)
    }
  }

  private func isAnyScreenCaptured(in windowScene: UIWindowScene) -> Bool {
    if windowScene.screen.isCaptured {
      return true
    }
    return UIScreen.screens.contains(where: { $0.isCaptured })
  }

  private func presentOverlayWindow(for windowScene: UIWindowScene) {
    let key = ObjectIdentifier(windowScene)
    if let existing = overlayWindows[key] {
      existing.windowLevel = .alert + 1
      existing.frame = windowScene.coordinateSpace.bounds
      existing.isHidden = false
      existing.rootViewController?.view.setNeedsLayout()
      existing.rootViewController?.view.layoutIfNeeded()
      return
    }
    let overlayWindow = UIWindow(windowScene: windowScene)
    overlayWindow.frame = windowScene.coordinateSpace.bounds
    overlayWindow.windowLevel = .alert + 1
    overlayWindow.rootViewController = PrivacyOverlayViewController()
    overlayWindow.isHidden = false
    overlayWindow.rootViewController?.view.layoutIfNeeded()
    overlayWindows[key] = overlayWindow
  }

  private func dismissOverlayWindow(for windowScene: UIWindowScene) {
    let key = ObjectIdentifier(windowScene)
    if let overlayWindow = overlayWindows.removeValue(forKey: key) {
      overlayWindow.isHidden = true
      overlayWindow.rootViewController = nil
    }
  }

  private func runOnMain(sync: Bool, _ block: @escaping () -> Void) {
    if Thread.isMainThread {
      block()
    } else if sync {
      DispatchQueue.main.sync(execute: block)
    } else {
      DispatchQueue.main.async(execute: block)
    }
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
      case "setBiometricLockEnabled":
        guard let args = call.arguments as? [String: Any],
              let enabled = args["enabled"] as? Bool else {
          result(FlutterError(code: "INVALID_ARGS", message: "Missing enabled flag", details: nil))
          return
        }
        PrivacyOverlayManager.shared.setBiometricLockEnabled(enabled)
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
