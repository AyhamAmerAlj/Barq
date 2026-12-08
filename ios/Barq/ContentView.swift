import SwiftUI
import Translation

private let slotColors: [Color] = [.yellow, .cyan, .green]

struct ContentView: View {
    @StateObject private var model = BarqModel()
    @State private var config: TranslationSession.Configuration?
    @State private var showSettings = false
    @State private var showHistory = false
    @State private var dragBox: CGRect?
    @State private var saver = false
    @State private var cinema = false

    var body: some View {
        ZStack {
            ZStack(alignment: .topLeading) {
                CameraPreview(camera: model.camera, boxes: model.profile.boxes, enabled: model.profile.enabled)
                ForEach(0..<3, id: \.self) { slot in
                    if model.profile.enabled[slot] || model.editing == slot {
                        let r = (model.editing == slot ? dragBox : nil) ?? model.profile.boxes[slot]
                        Rectangle()
                            .stroke(slotColors[slot], lineWidth: model.editing == slot ? 3 : 1)
                            .frame(width: r.width, height: r.height)
                            .offset(x: r.minX, y: r.minY)
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 10)
                .onChanged { v in
                    dragBox = CGRect(x: min(v.startLocation.x, v.location.x),
                                     y: min(v.startLocation.y, v.location.y),
                                     width: abs(v.location.x - v.startLocation.x),
                                     height: abs(v.location.y - v.startLocation.y))
                }
                .onEnded { _ in
                    if let b = dragBox, b.width > 40, b.height > 20 { model.setBox(b) }
                    dragBox = nil
                })
            .environment(\.layoutDirection, .leftToRight)
            .ignoresSafeArea()

            VStack(spacing: 8) {
                HStack {
                    Text("بَرق").font(.custom("Cairo", size: 24)).bold().foregroundStyle(.yellow)
                    Text("\(model.profile.name) • \(model.status)").font(.custom("Cairo", size: 12))
                    Spacer()
                    Button(model.paused ? "استئناف" : "إيقاف") { model.paused.toggle() }
                    Button("السجل") { showHistory = true }
                    Button("توفير") { saver = true }
                    Button("الإعدادات") { showSettings = true }
                }
                .buttonStyle(.borderedProminent).tint(.indigo)

                HStack {
                    Button("⚡ تحديد تلقائي") { model.autoDetect() }.disabled(model.detecting)
                    Button("أعد الجملة") { model.repeatLast() }
                    Button("وضع العاصفة") { cinema = true }
                }
                .buttonStyle(.bordered).tint(.yellow)

                Picker("المربع", selection: $model.editing) {
                    ForEach(0..<3, id: \.self) { Text(slotNames[$0]).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 320)

                Spacer()
                if !model.arabic.isEmpty {
                    Text(model.arabic)
                        .font(.custom("Cairo", size: 22))
                        .multilineTextAlignment(.center)
                        .padding(10)
                        .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 10))
                }
            }
            .padding()

            if cinema {
                StormView(model: model) { cinema = false }
            }

            if saver {
                Color.black.ignoresSafeArea()
                    .overlay(Text("وضع التوفير - المس للرجوع").foregroundStyle(.gray.opacity(0.5)))
                    .onTapGesture { saver = false }
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(model: model).environment(\.layoutDirection, .rightToLeft)
        }
        .sheet(isPresented: $showHistory) {
            HistoryView(model: model).environment(\.layoutDirection, .rightToLeft)
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            model.start()
            if config == nil { config = makeConfig(model.language) }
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
