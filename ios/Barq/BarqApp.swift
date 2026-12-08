import SwiftUI

@main
struct BarqApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(\.layoutDirection, .rightToLeft)
                .environment(\.font, .custom("Cairo", size: 16))
                .preferredColorScheme(.dark)
        }
    }
}
