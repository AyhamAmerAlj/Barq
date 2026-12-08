import SwiftUI
import Translation

struct ContentView: View {
    @StateObject private var model = BarqModel()
    @State private var config: TranslationSession.Configuration?
    @State private var live = false
    @State private var splash = true

    var body: some View {
        ZStack {
            if live {
                LiveView(model: model) { live = false }
            } else {
                TabView {
                    HomeView(model: model) { live = true }
                        .tabItem { Label("الرئيسية", systemImage: "bolt.fill") }
                    HistoryView(model: model)
                        .tabItem { Label("الحوارات", systemImage: "text.bubble.fill") }
                    ProfileView(model: model)
                        .tabItem { Label("حسابي", systemImage: "person.crop.circle.fill") }
                    SettingsView(model: model)
                        .tabItem { Label("الإعدادات", systemImage: "gearshape.fill") }
                }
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
                    let result = try await session.translate(model.prepared(line.text))
                    model.deliver(result.targetText, for: line)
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
