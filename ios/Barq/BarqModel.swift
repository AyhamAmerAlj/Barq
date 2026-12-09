import SwiftUI
import AVFoundation

struct Line {
    let id: Int
    let slot: Int
    let text: String
    let captured: Date
}

struct Entry: Identifiable, Codable, Equatable {
    var id = UUID()
    let english: String
    let arabic: String
}

/// ملف لعبة: أماكن المربعات والقاموس الخاص
struct Profile: Codable, Identifiable {
    var id = UUID()
    var name: String
    var boxes = [CGRect(x: 120, y: 240, width: 480, height: 90),
                 CGRect(x: 40, y: 60, width: 220, height: 90),
                 CGRect(x: 460, y: 60, width: 220, height: 90)]
    var enabled = [true, false, false]
    var glossary = ""
    /// ميل التلفزيون من المعايرة: [ميل الأعلى، ميل الأسفل، ارتفاع الأعلى، ارتفاع الأسفل]
    var tilt: [CGFloat]?
    /// حدود التلفزيون في صورة الكاميرا (من المعايرة)
    var screen: CGRect?
}

let slotNames = ["الحوار", "المهمة", "إضافي"]

@MainActor
final class BarqModel: ObservableObject {
    @Published var status = "امسح رمز QR من التلفزيون"
    @Published var english = ""
    @Published var arabic = ""
    @Published var history: [Entry] = []
    @Published var ocrMs = 0
    @Published var translateMs = 0
    @Published var totalMs = 0
    @Published var editing = 0
    @Published var detecting = false
    @Published var favorites: [Entry] = [] {
        didSet { if let data = try? JSONEncoder().encode(favorites) { store("favorites", data) } }
    }
    @Published var paused = false { didSet { if paused { clearAll() } } }

    @Published var profiles: [Profile] { didSet { saveProfiles(); clearDisabled(); syncCamera() } }
    @Published var current: Int { didSet { store("current", current); cache.removeAll(); clearAll(); history = Self.loadHistory(profile.id); syncCamera() } }

    @Published var textSize: Double { didSet { store("size", textSize); sendStyle() } }
    @Published var colorHex: String { didSet { store("color", colorHex); sendStyle() } }
    @Published var background: Double { didSet { store("bg", background); sendStyle() } }
    @Published var backgroundHex: String { didSet { store("bgColor", backgroundHex); sendStyle() } }
    @Published var bold: Bool { didSet { store("bold", bold); sendStyle() } }
    @Published var shadow: Bool { didSet { store("shadow", shadow); sendStyle() } }
    @Published var corner: Double { didSet { store("corner", corner); sendStyle() } }
    @Published var places: [CGPoint] {
        didSet { store("places", places.flatMap { [Double($0.x), Double($0.y)] }); sendStyle() }
    }
    @Published var hideSpeaker: Bool { didSet { store("hideSpeaker", hideSpeaker) } }
    @Published var enhance: Bool { didSet { store("enhance", enhance); camera.setEnhance(enhance) } }
    @Published var showEnglish: Bool { didSet { store("showEnglish", showEnglish) } }
    @Published var speak: Bool { didSet { store("speak", speak); if !speak { voice.stopSpeaking(at: .immediate) } } }
    @Published var speechRate: Double { didSet { store("rate", speechRate) } }
    @Published var language: String { didSet { store("lang", language); cache.removeAll(); camera.setLanguage(language) } }
    @Published var zoom = 1.0 { didSet { camera.setZoom(zoom) } }
    @Published var focusLocked = false { didSet { camera.setFocusLocked(focusLocked) } }

    @Published var totalLines = UserDefaults.standard.integer(forKey: "totalLines")
    @Published var totalSeconds = UserDefaults.standard.double(forKey: "totalSeconds")
    private var sessionStart: Date?
    /// text: الكتابة، voice: الصوت، auto: الكتابة وإن غابت فالصوت
    @Published var source = UserDefaults.standard.string(forKey: "source") ?? "text" {
        didSet { store("source", source); clearAll(); if sessionStart != nil { updateListener() } }
    }
    @Published var iraqi = UserDefaults.standard.bool(forKey: "iraqi") {
        didSet { store("iraqi", iraqi); cache.removeAll(); aiPausedUntil = .distantPast }
    }
    private let listener = SpeechListener()
    @Published var aboveText = UserDefaults.standard.bool(forKey: "aboveText") {
        didSet { store("aboveText", aboveText); clearAll() }
    }

    /// موضع أعلى مربع الحوار كنسبة من ارتفاع التلفزيون
    private var anchor: Double? {
        // مع بث البلي نغطي النص الأصلي لأن ترجمة التلفزيون لا تظهر في البث
        if streaming { return aboveText ? Double(streamBox.maxY) : nil }
        guard aboveText, let tv = profile.screen, tv.height > 0 else { return nil }
        let y = Double((profile.boxes[0].minY - tv.minY) / tv.height) - 0.01
        return min(max(y, 0.1), 1)
    }

    /// خلفية سوداء كاملة وخط أبيض مثل ترجمة الأفلام
    func cinemaStyle() {
        colorHex = "#FFFFFF"
        backgroundHex = "#000000"
        background = 1
        corner = 4
        shadow = false
        bold = true
    }
    private var lastWritten = Date.distantPast
    private var fromVoice = false
    private var aiPausedUntil = Date.distantPast

    let camera = CameraService()
    private let tv = TVLink()
    private let voice = AVSpeechSynthesizer()
    private var continuation: AsyncStream<Line>.Continuation?
    private var cache: [String: String] = [:]
    private var sent: [Int: Date] = [:]
    private var counter = 0
    private var latest = ["", "", ""]
    private var lastSeen = [Date(), Date(), Date()]
    private var started = false
    private var tvURL: URL?
    private var connected = false

    var profile: Profile { profiles[min(current, profiles.count - 1)] }

    init() {
        let d = UserDefaults.standard
        let saved = d.data(forKey: "profiles").flatMap { try? JSONDecoder().decode([Profile].self, from: $0) }
        let list = (saved?.isEmpty == false) ? saved! : [Profile(name: "GTA VI"), Profile(name: "لعبة عامة")]
        profiles = list
        current = min(max(d.integer(forKey: "current"), 0), list.count - 1)
        textSize = d.object(forKey: "size") as? Double ?? 32
        colorHex = d.string(forKey: "color") ?? "#FFFFFF"
        background = d.object(forKey: "bg") as? Double ?? 0.6
        backgroundHex = d.string(forKey: "bgColor") ?? "#000000"
        bold = d.bool(forKey: "bold")
        shadow = d.object(forKey: "shadow") as? Bool ?? true
        corner = d.object(forKey: "corner") as? Double ?? 16
        let p = d.array(forKey: "places") as? [Double] ?? []
        places = p.count == 6
            ? [CGPoint(x: p[0], y: p[1]), CGPoint(x: p[2], y: p[3]), CGPoint(x: p[4], y: p[5])]
            : [CGPoint(x: 0.5, y: 0.86), CGPoint(x: 0.8, y: 0.15), CGPoint(x: 0.2, y: 0.15)]
        hideSpeaker = d.bool(forKey: "hideSpeaker")
        enhance = d.object(forKey: "enhance") as? Bool ?? true
        showEnglish = d.bool(forKey: "showEnglish")
        speak = d.bool(forKey: "speak")
        speechRate = d.object(forKey: "rate") as? Double ?? 0.55
        language = d.string(forKey: "lang") ?? "en-US"
        history = Self.loadHistory(list[min(max(d.integer(forKey: "current"), 0), list.count - 1)].id)
        favorites = d.data(forKey: "favorites").flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
    }

    private static func loadHistory(_ id: UUID) -> [Entry] {
        UserDefaults.standard.data(forKey: "history-\(id)")
            .flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
    }

    private func saveHistory() {
        if let data = try? JSONEncoder().encode(history) { store("history-\(profile.id)", data) }
    }

    func clearHistory() {
        history.removeAll()
        saveHistory()
    }

    private func syncCamera() {
        camera.setTilt(profile.tilt)
        let words = profile.glossary.split(separator: "\n")
            .compactMap { $0.split(separator: "=").first.map { $0.trimmingCharacters(in: .whitespaces) } }
        camera.setWords(words)
    }

    private func store(_ key: String, _ value: Any) { UserDefaults.standard.set(value, forKey: key) }

    private func clearDisabled() {
        for slot in 0..<3 where !profile.enabled[slot] && !latest[slot].isEmpty { clear(slot) }
    }

    private func saveProfiles() {
        if let data = try? JSONEncoder().encode(profiles) { store("profiles", data) }
    }

    func setBox(_ rect: CGRect) {
        profiles[current].boxes[editing] = rect
        profiles[current].enabled[editing] = true
    }

    func addProfile(_ name: String) {
        let clean = name.trimmingCharacters(in: .whitespaces)
        guard !clean.isEmpty else { return }
        profiles.append(Profile(name: clean))
        current = profiles.count - 1
    }

    func deleteProfile() {
        guard profiles.count > 1 else { return }
        let index = current
        current = 0
        profiles.remove(at: index)
    }

    func start() {
        guard !started else { return }
        started = true
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: [.mixWithOthers])
        camera.setLanguage(language)
        camera.setEnhance(enhance)
        syncCamera()
        camera.onCalibrated = { [weak self] rect, tilt in
            Task { @MainActor in self?.calibrated(rect, tilt) }
        }
        camera.onText = { [weak self] slot, text, captured, ms in
            Task { @MainActor in self?.handle(slot, text, captured: captured, ms: ms) }
        }
        camera.onQR = { [weak self] code in
            Task { @MainActor in self?.pair(code) }
        }
        tv.onState = { [weak self] ok in
            Task { @MainActor in self?.stateChanged(ok) }
        }
        tv.onAck = { [weak self] id in
            Task { @MainActor in
                guard let self, let t = self.sent.removeValue(forKey: id) else { return }
                self.totalMs = Int(Date().timeIntervalSince(t) * 1000)
            }
        }
        camera.onDetected = { [weak self] rect in
            Task { @MainActor in self?.detected(rect) }
        }
        listener.onSentence = { [weak self] text in
            Task { @MainActor in self?.heard(text) }
        }
        listener.onProblem = { [weak self] message in
            Task { @MainActor in self?.status = message }
        }
        camera.start()
        if let saved = UserDefaults.standard.string(forKey: "tv") { pair(saved) }
    }

    private func stateChanged(_ ok: Bool) {
        connected = ok
        camera.scanQR = !ok
        if ok {
            status = "متصل بالتلفزيون"
            sendStyle()
        } else if let url = tvURL {
            status = "إعادة الاتصال..."
            Task {
                try? await Task.sleep(for: .seconds(3))
                if !self.connected, self.tvURL == url { self.tv.connect(url) }
            }
        }
    }

    func makeLineStream() -> AsyncStream<Line> {
        AsyncStream(bufferingPolicy: .bufferingNewest(6)) { self.continuation = $0 }
    }

    /// يهمل الجمل التي تجاوزها الزمن
    func isCurrent(_ line: Line) -> Bool { latest[line.slot] == line.text }

    private func pair(_ code: String) {
        guard code.hasPrefix("ws://"), let url = URL(string: code), url != tvURL || !connected else { return }
        camera.scanQR = false
        status = "جاري الاتصال..."
        store("tv", code)
        tvURL = url
        tv.connect(url)
    }

    func forgetTV() {
        UserDefaults.standard.removeObject(forKey: "tv")
        tvURL = nil
        connected = false
        tv.disconnect()
        camera.scanQR = true
        status = "امسح رمز QR من التلفزيون"
    }

    /// يهمل القراءات العشوائية ويحذف اسم المتكلم عند الطلب
    private func cleaned(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if hideSpeaker {
            text = text.replacingOccurrences(of: "^[A-Z][A-Za-z .']{1,20}:\\s*", with: "",
                                             options: .regularExpression)
        }
        let letters = text.filter(\.isLetter).count
        let visible = text.filter { !$0.isWhitespace }.count
        return letters >= 2 && letters * 2 >= visible ? text : ""
    }

    private func updateListener() {
        if source == "text" { listener.stop() } else { listener.start(language: language) }
    }

    private func heard(_ sentence: String) {
        guard !paused, !voice.isSpeaking else { return }
        // في الوضع التلقائي الأولوية للنص المكتوب
        if source == "auto", Date().timeIntervalSince(lastWritten) < 4 { return }
        latest[0] = sentence
        english = sentence
        fromVoice = true
        counter += 1
        let id = counter
        let line = Line(id: id, slot: 0, text: sentence, captured: Date())
        if let hit = cache[sentence] { deliver(hit, for: line) }
        else { continuation?.yield(line) }
        let seconds = max(4.0, Double(sentence.split(separator: " ").count) * 0.45)
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            if self.fromVoice, self.latest[0] == sentence { self.clear(0) }
        }
    }

    /// ترجمة عراقية بالذكاء الاصطناعي، وترجع nil لنستخدم ترجمة Apple
    func aiTranslation(_ line: Line) async -> String? {
        let key = Keychain.read()
        guard iraqi, !key.isEmpty, Date() > aiPausedUntil else { return nil }
        let context = history.prefix(4).reversed().map(\.english)
        let name = UserDefaults.standard.string(forKey: "aiModel") ?? "gemini-flash-latest"
        do {
            return try await Recap.translate(prepared(line.text), context: context,
                                             game: profile.name, key: key, model: name)
        } catch {
            aiPausedUntil = Date().addingTimeInterval(30)
            status = "الذكاء الاصطناعي متأخر، نستخدم ترجمة Apple"
            return nil
        }
    }

    private func handle(_ slot: Int, _ raw: String, captured: Date, ms: Int) {
        guard !paused else { return }
        let text = cleaned(raw)
        if slot == 0 {
            if source == "voice" { return }
            if text.isEmpty, fromVoice { return }
            if !text.isEmpty {
                lastWritten = Date()
                fromVoice = false
            }
        }
        ocrMs = ms
        if text.isEmpty {
            if !latest[slot].isEmpty, Date().timeIntervalSince(lastSeen[slot]) > 1.2 { clear(slot) }
            return
        }
        lastSeen[slot] = Date()
        // تجاهل الفروق الصغيرة في القراءة حتى لا ترمش الترجمة
        guard !nearlySame(text, latest[slot]) else { return }
        latest[slot] = text
        if slot == 0 { english = text }
        counter += 1
        let line = Line(id: counter, slot: slot, text: text, captured: captured)
        if let hit = cache[text] { deliver(hit, for: line) }
        else { continuation?.yield(line) }
    }

    private func nearlySame(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let x = Array(a.lowercased().filter { $0.isLetter || $0.isNumber })
        let y = Array(b.lowercased().filter { $0.isLetter || $0.isNumber })
        if x == y { return true }
        // الأرقام المختلفة تعني نصاً مختلفاً
        if x.filter(\.isNumber) != y.filter(\.isNumber) { return false }
        // تساوي الطول فقط: النص الذي يُكتب تدريجياً يجب أن يتحدّث
        guard x.count > 12, x.count == y.count else { return false }
        let changes = y.difference(from: x).count
        return changes <= max(2, x.count / 15)
    }

    /// يستبدل مصطلحات القاموس (سطر لكل مصطلح: Jason=جيسون)
    func prepared(_ text: String) -> String {
        var result = text
        for row in profile.glossary.split(separator: "\n") {
            let parts = row.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, !parts[0].isEmpty else { continue }
            let pattern = "\\b" + NSRegularExpression.escapedPattern(for: parts[0]) + "\\b"
            result = result.replacingOccurrences(
                of: pattern, with: NSRegularExpression.escapedTemplate(for: parts[1]),
                options: [.regularExpression, .caseInsensitive])
        }
        return result
    }

    func deliver(_ translation: String, for line: Line) {
        if cache.count > 800 { cache.removeAll() }
        cache[line.text] = translation
        guard isCurrent(line), !paused else { return }
        translateMs = Int(Date().timeIntervalSince(line.captured) * 1000)
        if sent.count > 50 { sent.removeAll() }
        sent[line.id] = line.captured
        send(line.slot, line.id, translation, original: line.text)
        guard line.slot == 0 else { return }
        arabic = translation
        history.insert(Entry(english: line.text, arabic: translation), at: 0)
        if history.count > 300 { history.removeLast() }
        saveHistory()
        totalLines += 1
        store("totalLines", totalLines)
        if speak { say(translation) }
    }

    private func send(_ slot: Int, _ id: Int, _ text: String, original: String) {
        var message: [String: Any] = ["type": "sub", "slot": slot, "id": id, "text": text,
                                      "original": showEnglish ? original : ""]
        if slot == 0, let anchor { message["anchor"] = anchor }
        tv.send(message)
    }

    func autoDetect() {
        detecting = true
        status = "أبحث عن الترجمة... اترك جملة ظاهرة"
        camera.detectSubtitle()
    }

    private func detected(_ rect: CGRect?) {
        detecting = false
        // في بث البلي الإحداثيات هي نفسها إحداثيات الشاشة
        if streaming {
            if let rect {
                streamBox = rect.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
                status = "تم تحديد مكان الحوار"
            } else {
                status = "لم أجد نصاً، حاول أثناء ظهور الحوار"
            }
            return
        }
        guard let rect, let box = camera.toViewRect?(rect), box.width > 40 else {
            status = "لم أجد نصاً، حاول أثناء ظهور الحوار"
            return
        }
        editing = 0
        setBox(box)
        status = "تم تحديد مكان الحوار"
    }

    private var streaming = false
    @Published var streamBox: CGRect = {
        let v = UserDefaults.standard.array(forKey: "streamBox") as? [Double] ?? []
        return v.count == 4 ? CGRect(x: v[0], y: v[1], width: v[2], height: v[3])
                            : CGRect(x: 0.15, y: 0.72, width: 0.7, height: 0.2)
    }() {
        didSet {
            let r = streamBox
            UserDefaults.standard.set([Double(r.minX), Double(r.minY), Double(r.width), Double(r.height)],
                                      forKey: "streamBox")
            if streaming { camera.setRegions(streamRegions) }
        }
    }

    /// مربعات المهمة والإضافي ثابتة في زوايا صورة البلي
    private var streamRegions: [Int: CGRect] {
        var regions = [0: streamBox]
        if profile.enabled[1] { regions[1] = CGRect(x: 0.02, y: 0.05, width: 0.32, height: 0.22) }
        if profile.enabled[2] { regions[2] = CGRect(x: 0.66, y: 0.05, width: 0.32, height: 0.22) }
        return regions
    }

    func beginStream() {
        streaming = true
        sessionStart = Date()
        UIApplication.shared.isIdleTimerDisabled = true
        camera.setTilt(nil)
        camera.setRegions(streamRegions)
        updateListener()
    }

    func endStream() {
        streaming = false
        if let start = sessionStart { totalSeconds += Date().timeIntervalSince(start) }
        sessionStart = nil
        store("totalSeconds", totalSeconds)
        UIApplication.shared.isIdleTimerDisabled = false
        camera.setRegions([:])
        listener.stop()
        camera.setTilt(profile.tilt)
        clearAll()
    }

    func beginSession() {
        sessionStart = Date()
        UIApplication.shared.isIdleTimerDisabled = true
        camera.setRunning(true)
        updateListener()
    }

    func endSession() {
        if let start = sessionStart { totalSeconds += Date().timeIntervalSince(start) }
        sessionStart = nil
        store("totalSeconds", totalSeconds)
        UIApplication.shared.isIdleTimerDisabled = false
        camera.setRunning(false)
        listener.stop()
        clearAll()
    }

    func calibrate() {
        detecting = true
        status = "أبحث عن حدود التلفزيون... خلي الشاشة كلها ظاهرة"
        camera.calibrate()
    }

    private func calibrated(_ rect: CGRect?, _ tilt: [CGFloat]) {
        detecting = false
        guard let rect, let tv = camera.toViewRect?(rect), tv.width > 150 else {
            status = "لم أجد التلفزيون، قرّب الموبايل واجعل الشاشة مضيئة"
            return
        }
        func part(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
            CGRect(x: tv.minX + x * tv.width, y: tv.minY + y * tv.height,
                   width: w * tv.width, height: h * tv.height)
        }
        var updated = profile
        updated.boxes = [part(0.12, 0.70, 0.76, 0.24), part(0.02, 0.05, 0.32, 0.2),
                         part(0.66, 0.05, 0.32, 0.2)]
        updated.tilt = tilt
        updated.screen = tv
        profiles[current] = updated
        status = "تمت المعايرة"
    }

    func repeatLast() {
        guard let last = history.first else { return }
        counter += 1
        arabic = last.arabic
        send(0, counter, last.arabic, original: last.english)
        if speak { say(last.arabic) }
    }

    func toggleFavorite(_ entry: Entry) {
        if let i = favorites.firstIndex(where: { $0.english == entry.english }) { favorites.remove(at: i) }
        else { favorites.insert(entry, at: 0) }
    }

    func isFavorite(_ entry: Entry) -> Bool { favorites.contains { $0.english == entry.english } }

    func say(_ text: String) {
        voice.stopSpeaking(at: .immediate)
        listener.muted = true
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            while self.voice.isSpeaking { try? await Task.sleep(for: .milliseconds(200)) }
            self.listener.muted = false
        }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "ar-SA")
        utterance.rate = Float(speechRate)
        voice.speak(utterance)
    }

    private func clear(_ slot: Int) {
        latest[slot] = ""
        if slot == 0 { arabic = "" }
        counter += 1
        tv.send(["type": "sub", "slot": slot, "id": counter, "text": ""])
    }

    func clearAll() { (0..<3).forEach { clear($0) } }

    func sendTest() {
        for slot in 0..<3 {
            counter += 1
            tv.send(["type": "sub", "slot": slot, "id": counter, "text": "بَرق: \(slotNames[slot]) ⚡"])
        }
    }

    var historyText: String {
        history.reversed().map { "\($0.english)\n\($0.arabic)" }.joined(separator: "\n\n")
    }

    private func sendStyle() {
        tv.send(["type": "style", "size": textSize, "color": colorHex,
                 "background": background, "backgroundColor": backgroundHex,
                 "bold": bold, "shadow": shadow, "corner": corner,
                 "places": places.flatMap { [Double($0.x), Double($0.y)] }])
    }
}
