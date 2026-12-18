import AVFoundation
import UIKit

@main
final class App: UIResponder, UIApplicationDelegate {
    func application(
        _ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        return true
    }
}

@objc(LanternScene)
final class LanternScene: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        window = UIWindow(windowScene: scene)
        window?.rootViewController = Browser()
        window?.makeKeyAndVisible()
    }
    func sceneWillResignActive(_ scene: UIScene) {
        guard let browser = window?.rootViewController as? Browser else { return }
        browser.remote.cancelPress()
        browser.player.pause()
    }
}
