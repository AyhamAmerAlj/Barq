import AVFoundation
import Speech

/// يسمع صوت اللعبة من المايك ويحوله إلى نص إنگليزي، جملة عند كل توقف
final class SpeechListener {
    var onSentence: ((String) -> Void)?
    var onProblem: ((String) -> Void)?
    /// أثناء نطق الترجمة العربية لا نسمع حتى لا نلتقط صوتنا
    var muted = false

    private let engine = AVAudioEngine()
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?
    private var pending = ""
    private var timer: Timer?
    private var running = false
    private var generation = 0

    @MainActor func start(language: String) {
        stop()
        running = true
        let wanted = generation
        SFSpeechRecognizer.requestAuthorization { status in
            AVAudioApplication.requestRecordPermission { mic in
                Task { @MainActor in
                    guard self.running, self.generation == wanted else { return }
                    guard status == .authorized, mic else {
                        self.onProblem?("اسمح بالمايك والتعرف على الكلام من إعدادات الآيفون")
                        return
                    }
                    self.begin(language)
                }
            }
        }
    }

    @MainActor private func begin(_ language: String) {
        recognizer = SFSpeechRecognizer(locale: Locale(identifier: language))
        guard recognizer?.isAvailable == true else {
            onProblem?("التعرف على الكلام غير متاح حالياً")
            return
        }
        do {
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.playAndRecord, options: [.mixWithOthers, .defaultToSpeaker])
            try audio.setActive(true)
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0 else {
                onProblem?("المايك غير متاح")
                return
            }
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
                guard let self, !self.muted else { return }
                self.lock.lock()
                self.request?.append(buffer)
                self.lock.unlock()
            }
            engine.prepare()
            try engine.start()
            listen()
        } catch {
            onProblem?("خطأ صوت: \(error.localizedDescription)")
        }
    }

    @MainActor private func listen() {
        guard running, let recognizer else { return }
        let new = SFSpeechAudioBufferRecognitionRequest()
        new.shouldReportPartialResults = true
        new.addsPunctuation = true
        if recognizer.supportsOnDeviceRecognition { new.requiresOnDeviceRecognition = true }
        lock.lock()
        request = new
        lock.unlock()
        generation += 1
        let mine = generation
        pending = ""
        task = recognizer.recognitionTask(with: new) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let done = result?.isFinal == true
            let failed = error != nil
            Task { @MainActor in
                guard let self, self.generation == mine else { return }
                if let text, !text.isEmpty {
                    self.pending = text
                    self.timer?.invalidate()
                    if done || text.split(separator: " ").count >= 20 {
                        self.flush()
                    } else {
                        self.timer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: false) { _ in
                            Task { @MainActor in self.flush() }
                        }
                    }
                } else if failed {
                    // لا يوجد كلام: نعيد الاستماع بعد لحظة
                    self.generation += 1
                    try? await Task.sleep(for: .seconds(1))
                    self.listen()
                }
            }
        }
    }

    @MainActor private func flush() {
        timer?.invalidate()
        let sentence = pending
        pending = ""
        generation += 1
        task?.cancel()
        if !sentence.isEmpty { onSentence?(sentence) }
        listen()
    }

    @MainActor func stop() {
        guard running else { return }
        running = false
        generation += 1
        timer?.invalidate()
        task?.cancel()
        lock.lock()
        request = nil
        lock.unlock()
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: [.mixWithOthers])
    }
}
