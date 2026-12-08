import SwiftUI

/// الواجهة بالطول، وشاشة الترجمة فقط بالعرض
final class AppDelegate: NSObject, UIApplicationDelegate {
    static var mask: UIInterfaceOrientationMask = .portrait

    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Self.mask
    }

    @MainActor static func rotate(_ new: UIInterfaceOrientationMask) {
        mask = new
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.windows.first?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: new)) { _ in }
        }
    }
}

@main
struct BarqApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    init() {
        // عناوين الصفحات وشريط الأقسام تتبع UIKit فنضبط خطها هنا
        func cairo(_ size: CGFloat) -> UIFont {
            UIFont(descriptor: UIFontDescriptor(fontAttributes: [.family: "Cairo"]), size: size)
        }
        UINavigationBar.appearance().titleTextAttributes = [.font: cairo(18)]
        UINavigationBar.appearance().largeTitleTextAttributes = [.font: cairo(32)]
        UITabBarItem.appearance().setTitleTextAttributes([.font: cairo(11)], for: .normal)
        UISegmentedControl.appearance().setTitleTextAttributes([.font: cairo(13)], for: .normal)
        UIBarButtonItem.appearance().setTitleTextAttributes([.font: cairo(16)], for: .normal)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(\.layoutDirection, .rightToLeft)
                .environment(\.font, .custom("Cairo", size: 16))
                .preferredColorScheme(.dark)
                .tint(.yellow)
        }
    }
}
