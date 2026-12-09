import SwiftUI
import Translation

struct ContentView: View {
    @StateObject private var model = BarqModel()
    @State private var config: TranslationSession.Configuration?
    @State private var live = false
    @State private var ps5 = false
    @State private var splash = true
    @AppStorage("seenGuide") private var seenGuide = false

    var body: some View {
        ZStack {
            if ps5 {
                StreamView(model: model) { ps5 = false }
            } else if live {
                LiveView(model: model) { live = false }
            } else {
                TabView {
                    HomeView(model: model, startPS5: { ps5 = true }) { live = true }
                        .tabItem { Label("الرئيسية", systemImage: "bolt.fill") }
                    HistoryView(model: model)
                        .tabItem { Label("الحوارات", systemImage: "text.bubble.fill") }
                    ProfileView(model: model)
                        .tabItem { Label("حسابي", systemImage: "person.crop.circle.fill") }
                    SettingsView(model: model)
                        .tabItem { Label("الإعدادات", systemImage: "gearshape.fill") }
                }
            }
            if !seenGuide {
                GuideView { seenGuide = true }
                    .background(Color(hex: "#0B1538").ignoresSafeArea())
            }
            if splash { Splash().transition(.opacity) }
        }
        .task {
            model.start()
            if config == nil { config = makeConfig(model.language) }
            try? await Task.sleep(for: .seconds(1.2))
            withAnimation(.smooth) { splash = false }
        }
        .onChange(of: model.language) { _, new in config = makeConfig(new) }
        .translationTask(config) { session in
            let lines = model.makeLineStream()
            do { try await session.prepareTranslation() }
            catch { model.status = "نزّل لغة اللعبة والعربية للترجمة" }
            for await line in lines {
                guard model.isCurrent(line) else { continue }
                do {
                    if let smart = await model.aiTranslation(line) {
                        model.deliver(smart, for: line)
                    } else {
                        let result = try await session.translate(model.prepared(line.text))
                        model.deliver(result.targetText, for: line)
                    }
                } catch {
                    model.status = "خطأ ترجمة: \(error.localizedDescription)"
                }
            }
        }
    }

    private func makeConfig(_ language: String) -> TranslationSession.Configuration {
        .init(source: Locale.Language(identifier: String(language.prefix(2))),
              target: Locale.Language(identifier: "ar"))
    }
}
