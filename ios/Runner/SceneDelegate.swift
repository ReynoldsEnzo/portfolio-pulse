import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  override func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(handleScreenCaptureChange),
      name: UIScreen.capturedDidChangeNotification,
      object: nil
    )
    PrivacyOverlayManager.shared.updateForScreenCaptureOnAllScenes()
  }

  override func sceneDidDisconnect(_ scene: UIScene) {
    NotificationCenter.default.removeObserver(
      self,
      name: UIScreen.capturedDidChangeNotification,
      object: nil
    )
    PrivacyOverlayManager.shared.removeOverlay(for: scene)
    super.sceneDidDisconnect(scene)
  }

  override func sceneWillResignActive(_ scene: UIScene) {
    if let windowScene = scene as? UIWindowScene {
      PrivacyOverlayManager.shared.showOverlay(for: windowScene)
    } else {
      PrivacyOverlayManager.shared.showOverlay(on: window)
    }
    super.sceneWillResignActive(scene)
  }

  override func sceneDidEnterBackground(_ scene: UIScene) {
    if let windowScene = scene as? UIWindowScene {
      PrivacyOverlayManager.shared.showOverlay(for: windowScene)
    } else {
      PrivacyOverlayManager.shared.showOverlay(on: window)
    }
    super.sceneDidEnterBackground(scene)
  }

  override func sceneWillEnterForeground(_ scene: UIScene) {
    super.sceneWillEnterForeground(scene)
    PrivacyOverlayManager.shared.updateForScreenCaptureOnAllScenes()
  }

  override func sceneDidBecomeActive(_ scene: UIScene) {
    super.sceneDidBecomeActive(scene)
    if let windowScene = scene as? UIWindowScene {
      PrivacyOverlayManager.shared.hideOverlay(for: windowScene)
    } else {
      PrivacyOverlayManager.shared.hideOverlay(on: window)
    }
  }

  @objc private func handleScreenCaptureChange() {
    PrivacyOverlayManager.shared.updateForScreenCaptureOnAllScenes()
  }
}
