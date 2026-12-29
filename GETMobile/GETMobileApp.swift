import SwiftUI

@main
struct GETMobileApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .onChange(of: scenePhase) { newPhase in
            // Keep the screen from auto-locking while GET Mobile is in the
            // foreground. Mainly for flashing - a lock mid-write would be a
            // genuinely bad interruption, not just an inconvenience - but
            // this also keeps long HSL/standard logging sessions running
            // without the screen dimming/locking mid-drive. Only active
            // while actually in the foreground: backgrounding the app (or
            // switching away) lets the phone lock normally again, so this
            // doesn't drain the battery or override the user's lock
            // settings any time they're not actually using the app.
            UIApplication.shared.isIdleTimerDisabled = (newPhase == .active)
        }
    }
}

/// Lets one screen (the Sport dashboard) force landscape.
final class AppDelegate: NSObject, UIApplicationDelegate {
    static var normal: UIInterfaceOrientationMask {
        UIDevice.current.userInterfaceIdiom == .pad ? .all : .allButUpsideDown
    }
    private static var locked: UIInterfaceOrientationMask?

    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Self.locked ?? Self.normal
    }

    @MainActor static func lock(_ mask: UIInterfaceOrientationMask?) {
        locked = mask
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.windows.first?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask ?? normal))
        }
    }
}
