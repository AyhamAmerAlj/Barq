import SwiftUI

struct Line {
    let id: Int
    let text: String
    let captured: Date
}

@MainActor
final class BarqModel: ObservableObject {
    @Published var status = "امسح رمز QR من التلفزيون"
    @Published var english = ""
    @Published var arabic = ""
    @Published var ocrMs = 0
    @Published var translateMs = 0
    @Published var totalMs = 0
    @Published var box = CGRect(x: 120, y: 240, width: 480, height: 90)
    @Published var textSize = 32.0 { didSet { sendStyle() } }
    @Published var colorHex = "#FFFFFF" { didSet { sendStyle() } }
    @Published var background = 0.6 { didSet { sendStyle() } }
    @Published var position = 0.08 { didSet { sendStyle() } }

    let camera = CameraService()
    private let tv = TVLink()
    private var continuation: AsyncStream<Line>.Continuation?
    private var cache: [String: String] = [:]
    private var sent: [Int: Date] = [:]
    private var counter = 0
    private var lastText = ""
    private var lastSeen = Date()
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        camera.onText = { [weak self] text, captured, ms in
            Task { @MainActor in self?.handle(text, captured: captured, ms: ms) }
        }
        camera.onQR = { [weak self] code in
            Task { @MainActor in self?.pair(code) }
        }
        tv.onState = { [weak self] connected in
            Task { @MainActor in
                guard let self else { return }
                self.status = connected ? "متصل بالتلفزيون" : "انقطع الاتصال، امسح الرمز"
                self.camera.scanQR = !connected
                if connected { self.sendStyle() }
            }
        }
        tv.onAck = { [weak self] id in
            Task { @MainActor in
                guard let self, let t = self.sent.removeValue(forKey: id) else { return }
                self.totalMs = Int(Date().timeIntervalSince(t) * 1000)
            }
        }
        camera.start()
        if let saved = UserDefaults.standard.string(forKey: "tv") { pair(saved) }
    }

    func makeLineStream() -> AsyncStream<Line> {
        // نحتفظ بأحدث جملة فقط ونهمل القديمة
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { self.continuation = $0 }
    }

    private func pair(_ code: String) {
        guard code.hasPrefix("ws://"), let url = URL(string: code) else { return }
        camera.scanQR = false
        status = "جاري الاتصال..."
        UserDefaults.standard.set(code, forKey: "tv")
        tv.connect(url)
    }

    func forgetTV() {
        UserDefaults.standard.removeObject(forKey: "tv")
        tv.disconnect()
        camera.scanQR = true
        status = "امسح رمز QR من التلفزيون"
    }

    private func handle(_ text: String, captured: Date, ms: Int) {
        ocrMs = ms
        if text.isEmpty {
            if !lastText.isEmpty, Date().timeIntervalSince(lastSeen) > 1.2 {
                lastText = ""
                arabic = ""
                counter += 1
                tv.send(["type": "sub", "id": counter, "text": ""])
            }
            return
        }
        lastSeen = Date()
        guard text != lastText else { return }
        lastText = text
        english = text
        counter += 1
        let line = Line(id: counter, text: text, captured: captured)
        if let hit = cache[text] { deliver(hit, for: line) }
        else { continuation?.yield(line) }
    }

    func deliver(_ translation: String, for line: Line) {
        if cache.count > 500 { cache.removeAll() }
        cache[line.text] = translation
        guard line.text == lastText else { return }
        arabic = translation
        translateMs = Int(Date().timeIntervalSince(line.captured) * 1000)
        if sent.count > 50 { sent.removeAll() }
        sent[line.id] = line.captured
        tv.send(["type": "sub", "id": line.id, "text": translation])
    }

    func sendTest() {
        counter += 1
        tv.send(["type": "sub", "id": counter, "text": "بَرق يعمل بنجاح ⚡"])
    }

    private func sendStyle() {
        tv.send(["type": "style", "size": textSize, "color": colorHex,
                 "background": background, "position": position])
    }
}
