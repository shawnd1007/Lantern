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
        self.scene(scene, openURLContexts: options.urlContexts)
    }
    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
        guard let browser = window?.rootViewController as? Browser else { return }
        for context in contexts { browser.receive(context.url) }
    }
    func sceneDidBecomeActive(_ scene: UIScene) {
        (window?.rootViewController as? Browser)?.returned()
    }
    func sceneWillResignActive(_ scene: UIScene) {
        guard let browser = window?.rootViewController as? Browser else { return }
        browser.remote.cancelPress()
        browser.suspendPlayback()
        browser.player.pause()
    }
}
