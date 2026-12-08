import SwiftUI
import Translation

struct ContentView: View {
    @StateObject private var model = BarqModel()
    @State private var config: TranslationSession.Configuration?
    @State private var showSettings = false
    @State private var dragBox: CGRect?

    var body: some View {
        ZStack {
            // الكاميرا والتحديد بإحداثيات من اليسار لليمين
            ZStack(alignment: .topLeading) {
                CameraPreview(camera: model.camera, box: model.box)
                Rectangle()
                    .stroke(Color.yellow, lineWidth: 2)
                    .frame(width: shownBox.width, height: shownBox.height)
                    .offset(x: shownBox.minX, y: shownBox.minY)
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
                    if let b = dragBox, b.width > 40, b.height > 20 { model.box = b }
                    dragBox = nil
                })
            .environment(\.layoutDirection, .leftToRight)
            .ignoresSafeArea()

            VStack {
                HStack {
                    Text("بَرق").font(.custom("Cairo", size: 24)).bold().foregroundStyle(.yellow)
                    Text(model.status).font(.custom("Cairo", size: 13))
                    Spacer()
                    Button("الإعدادات") { showSettings = true }
                        .buttonStyle(.borderedProminent).tint(.indigo)
                }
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
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(model: model)
                .environment(\.layoutDirection, .rightToLeft)
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            model.start()
            if config == nil {
                config = .init(source: Locale.Language(identifier: "en"),
                               target: Locale.Language(identifier: "ar"))
            }
        }
        .translationTask(config) { session in
            let lines = model.makeLineStream()
            do { try await session.prepareTranslation() }
            catch { model.status = "نزّل لغتي الإنگليزية والعربية للترجمة" }
            for await line in lines {
                do {
                    let result = try await session.translate(line.text)
                    model.deliver(result.targetText, for: line)
                } catch {
                    model.status = "خطأ ترجمة: \(error.localizedDescription)"
                }
            }
        }
    }

    private var shownBox: CGRect { dragBox ?? model.box }
}

struct SettingsView: View {
    @ObservedObject var model: BarqModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("شكل الترجمة على التلفزيون") {
                    VStack(alignment: .leading) {
                        Text("حجم الخط: \(Int(model.textSize))")
                        Slider(value: $model.textSize, in: 18...60, step: 1)
                    }
                    Picker("اللون", selection: $model.colorHex) {
                        Text("أبيض").tag("#FFFFFF")
                        Text("أصفر").tag("#FFD60A")
                        Text("سماوي").tag("#64D2FF")
                    }
                    VStack(alignment: .leading) {
                        Text("عتمة الخلفية")
                        Slider(value: $model.background, in: 0...1)
                    }
                    VStack(alignment: .leading) {
                        Text("الارتفاع عن أسفل الشاشة")
                        Slider(value: $model.position, in: 0...0.8)
                    }
                    Button("إرسال جملة تجريبية") { model.sendTest() }
                }
                Section("قياس السرعة (مللي ثانية)") {
                    LabeledContent("قراءة النص", value: "\(model.ocrMs)")
                    LabeledContent("حتى انتهاء الترجمة", value: "\(model.translateMs)")
                    LabeledContent("حتى الظهور على التلفزيون", value: "\(model.totalMs)")
                    Text(model.english).font(.footnote)
                }
                Section {
                    Button("فصل التلفزيون", role: .destructive) { model.forgetTV() }
                }
            }
            .navigationTitle("الإعدادات")
            .toolbar { Button("تم") { dismiss() } }
        }
    }
}
