import AVFoundation
import CoreImage
import SwiftUI
import Vision

final class CameraService: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    var onText: ((Int, String, Date, Int) -> Void)?
    var onQR: ((String) -> Void)?
    /// نتيجة البحث التلقائي بإحداثيات الكاميرا، أو nil إذا لم يُعثر على نص
    var onDetected: ((CGRect?) -> Void)?
    var toViewRect: ((CGRect) -> CGRect)?
    private var detectUntil: Date?
    var onCalibrated: ((CGRect?, [CGFloat]) -> Void)?
    private var calibrateUntil: Date?
    private var tilt: [CGFloat]?
    private var words: [String] = []
    private var enhance = true
    private var wanted = false

    private let queue = DispatchQueue(label: "barq.camera")
    private let output = AVCaptureVideoDataOutput()
    private var device: AVCaptureDevice?
    // القيم التالية تُقرأ وتُكتب على queue فقط
    private var regions: [Int: CGRect] = [:]
    private var scanning = true
    private var previous: [Int: [UInt8]] = [:]
    private var lastOCR: [Int: Date] = [:]
    private var lastQR = Date.distantPast
    private var language = "en-US"

    var scanQR: Bool {
        get { queue.sync { scanning } }
        set { queue.async { self.scanning = newValue } }
    }

    func setRegions(_ new: [Int: CGRect]) {
        queue.async {
            let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
            self.regions = new.mapValues { $0.intersection(unit) }.filter { !$0.value.isEmpty }
        }
    }

    func setTilt(_ value: [CGFloat]?) { queue.async { self.tilt = value } }
    func setWords(_ value: [String]) { queue.async { self.words = value } }
    func setEnhance(_ value: Bool) { queue.async { self.enhance = value } }
    func setRunning(_ value: Bool) {
        queue.async {
            self.wanted = value
            guard !self.session.inputs.isEmpty else { return }
            if value, !self.session.isRunning { self.session.startRunning() }
            if !value, self.session.isRunning { self.session.stopRunning() }
        }
    }

    func calibrate() { queue.async { self.calibrateUntil = Date().addingTimeInterval(8) } }

    private func findScreen(_ handler: VNImageRequestHandler, width: CGFloat, height: CGFloat) {
        let request = VNDetectRectanglesRequest()
        request.minimumSize = 0.35
        request.minimumAspectRatio = 0.4
        request.maximumAspectRatio = 0.75
        request.minimumConfidence = 0.6
        request.maximumObservations = 5
        request.quadratureTolerance = 25
        try? handler.perform([request])
        let found: [VNRectangleObservation] = request.results ?? []
        guard let tv = found.max(by: { a, b in
            a.boundingBox.width * a.boundingBox.height < b.boundingBox.width * b.boundingBox.height
        }) else { return }
        func slope(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
            let dx: CGFloat = max((b.x - a.x) * width, 1)
            return (b.y - a.y) * height / dx
        }
        let top: CGFloat = slope(tv.topLeft, tv.topRight)
        let bottom: CGFloat = slope(tv.bottomLeft, tv.bottomRight)
        let topY: CGFloat = (tv.topLeft.y + tv.topRight.y) / 2
        let bottomY: CGFloat = (tv.bottomLeft.y + tv.bottomRight.y) / 2
        let box = tv.boundingBox
        calibrateUntil = nil
        onCalibrated?(CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height),
                      [top, bottom, topY, bottomY])
    }

    /// يقص المنطقة ويعدل ميلانها ويقوي تباينها قبل القراءة
    private func prepare(_ pixels: CVPixelBuffer, _ region: CGRect) -> CIImage {
        let source = CIImage(cvPixelBuffer: pixels)
        let w: CGFloat = source.extent.width
        let h: CGFloat = source.extent.height
        let rect = CGRect(x: region.minX * w, y: (1 - region.maxY) * h,
                          width: region.width * w, height: region.height * h)
        var image: CIImage
        if let t = tilt, t.count == 4, t[2] > t[3] {
            let ratio: CGFloat = min(max((rect.midY / h - t[3]) / (t[2] - t[3]), 0), 1)
            let slope: CGFloat = t[1] + (t[0] - t[1]) * ratio
            let rise: CGFloat = slope * rect.width / 2
            image = source.applyingFilter("CIPerspectiveCorrection", parameters: [
                "inputTopLeft": CIVector(x: rect.minX, y: rect.maxY - rise),
                "inputTopRight": CIVector(x: rect.maxX, y: rect.maxY + rise),
                "inputBottomLeft": CIVector(x: rect.minX, y: rect.minY - rise),
                "inputBottomRight": CIVector(x: rect.maxX, y: rect.minY + rise)
            ])
        } else {
            image = source.cropped(to: rect)
        }
        if enhance {
            image = image.applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: 0.0, kCIInputContrastKey: 1.25])
            if image.extent.height < 200 {
                image = image.transformed(by: CGAffineTransform(scaleX: 2, y: 2))
            }
        }
        return image
    }

    func detectSubtitle() {
        queue.async { self.detectUntil = Date().addingTimeInterval(8) }
    }

    private func detect(_ handler: VNImageRequestHandler) {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        request.recognitionLanguages = [language]
        try? handler.perform([request])
        // إحداثيات Vision تبدأ من الأسفل: نأخذ النص في النصف السفلي والوسط
        let boxes: [CGRect] = (request.results ?? []).map { $0.boundingBox }
        let lines: [CGRect] = boxes.filter { (box: CGRect) -> Bool in
            let low: Bool = box.midY < 0.45
            let centered: Bool = box.midX > 0.25 && box.midX < 0.75
            return low && centered && box.width > 0.12
        }
        guard let widest: CGRect = lines.max(by: { $0.width < $1.width }) else { return }
        var union: CGRect = widest
        for line in lines where abs(line.midY - widest.midY) < 0.12 {
            union = union.union(line)
        }
        // هامش واسع لأن طول الجمل يتغير
        let width: CGFloat = min(max(union.width * 1.5, 0.6), 1.0)
        let height: CGFloat = union.height + 0.1
        let x: CGFloat = max(union.midX - width / 2.0, 0.0)
        let y: CGFloat = max(1.0 - union.maxY - 0.05, 0.0)
        detectUntil = nil
        onDetected?(CGRect(x: x, y: y, width: width, height: height))
    }

    func setLanguage(_ code: String) {
        queue.async { self.language = code }
    }

    func setZoom(_ value: Double) {
        configureDevice { $0.videoZoomFactor = min(max(CGFloat(value), 1), $0.activeFormat.videoMaxZoomFactor) }
    }

    func setFocusLocked(_ locked: Bool) {
        configureDevice {
            let mode: AVCaptureDevice.FocusMode = locked ? .locked : .continuousAutoFocus
            if $0.isFocusModeSupported(mode) { $0.focusMode = mode }
        }
    }

    private func configureDevice(_ change: @escaping (AVCaptureDevice) -> Void) {
        queue.async {
            guard let d = self.device, (try? d.lockForConfiguration()) != nil else { return }
            change(d)
            d.unlockForConfiguration()
        }
    }

    func start() {
        AVCaptureDevice.requestAccess(for: .video) { granted in
            guard granted else { return }
            self.queue.async { self.configure() }
        }
    }

    private func configure() {
        session.automaticallyConfiguresApplicationAudioSession = false
        session.beginConfiguration()
        session.sessionPreset = .hd1920x1080
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input), session.canAddOutput(output) else {
            session.commitConfiguration()
            return
        }
        self.device = device
        session.addInput(input)
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String:
                                    kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        session.addOutput(output)
        session.commitConfiguration()
        if wanted { session.startRunning() }
    }

    func captureOutput(_ o: AVCaptureOutput, didOutput sample: CMSampleBuffer, from c: AVCaptureConnection) {
        guard let pixels = CMSampleBufferGetImageBuffer(sample) else { return }
        process(pixels)
    }

    private let busyLock = NSLock()
    private var busy = false

    /// صور من بث البلي: نهمل الصورة إذا كنا مشغولين بالسابقة
    func feed(_ pixels: CVPixelBuffer) {
        busyLock.lock()
        let skip = busy
        busy = true
        busyLock.unlock()
        guard !skip else { return }
        queue.async {
            self.process(pixels)
            self.busyLock.lock()
            self.busy = false
            self.busyLock.unlock()
        }
    }

    private func process(_ pixels: CVPixelBuffer) {
        let now = Date()
        let handler = VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .up)

        if scanning, now.timeIntervalSince(lastQR) > 0.3 {
            lastQR = now
            let qr = VNDetectBarcodesRequest()
            qr.symbologies = [.qr]
            try? handler.perform([qr])
            if let code = qr.results?.first?.payloadStringValue, code.hasPrefix("ws://") {
                onQR?(code)
                return
            }
        }

        if let deadline = detectUntil {
            if now > deadline {
                detectUntil = nil
                onDetected?(nil)
            } else if now.timeIntervalSince(lastQR) > 0.25 {
                lastQR = now
                detect(handler)
            }
        }

        if let deadline = calibrateUntil {
            if now > deadline {
                calibrateUntil = nil
                onCalibrated?(nil, [])
            } else {
                findScreen(handler, width: CGFloat(CVPixelBufferGetWidth(pixels)),
                           height: CGFloat(CVPixelBufferGetHeight(pixels)))
            }
        }

        for slot in regions.keys.sorted() {
            guard let region = regions[slot] else { continue }
            // الحوار له الأولوية، والمربعات الأخرى تُفحص أقل
            let last = lastOCR[slot] ?? .distantPast
            let minimum = slot == 0 ? 0.08 : 0.8
            guard now.timeIntervalSince(last) > minimum else { continue }
            let current = fingerprint(pixels, region)
            let old = previous[slot] ?? []
            let changed = old.count != current.count ||
                zip(old, current).filter { abs(Int($0) - Int($1)) > 28 }.count > 6
            guard changed || now.timeIntervalSince(last) > (slot == 0 ? 0.5 : 1.5) else { continue }
            previous[slot] = current
            lastOCR[slot] = now
            read(pixels, slot: slot, region: region, captured: now)
        }
    }

    private func read(_ pixels: CVPixelBuffer, slot: Int, region: CGRect, captured: Date) {
        let started = Date()
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = [language]
        request.usesLanguageCorrection = true
        request.customWords = words
        let handler = VNImageRequestHandler(ciImage: prepare(pixels, region), orientation: .up)
        try? handler.perform([request])
        let text = (request.results ?? [])
            .sorted { $0.boundingBox.midY > $1.boundingBox.midY }
            .compactMap { $0.topCandidates(1).first }
            .filter { $0.confidence > 0.4 }
            .map { $0.string }
            .joined(separator: " ")
        onText?(slot, text, captured, Int(Date().timeIntervalSince(started) * 1000))
    }

    /// عينة 64×16 من إضاءة المنطقة المحددة
    private func fingerprint(_ buffer: CVPixelBuffer, _ region: CGRect) -> [UInt8] {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else { return [] }
        let w = CVPixelBufferGetWidthOfPlane(buffer, 0)
        let h = CVPixelBufferGetHeightOfPlane(buffer, 0)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        var out: [UInt8] = []
        for row in 0..<16 {
            for col in 0..<64 {
                let x = Int((region.minX + region.width * (CGFloat(col) + 0.5) / 64) * CGFloat(w))
                let y = Int((region.minY + region.height * (CGFloat(row) + 0.5) / 16) * CGFloat(h))
                out.append(bytes[min(max(y, 0), h - 1) * stride + min(max(x, 0), w - 1)])
            }
        }
        return out
    }
}

final class PreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    var boxes: [CGRect] = []
    var enabled: [Bool] = []
    var camera: CameraService?
    private var retrying = false

    override func layoutSubviews() {
        super.layoutSubviews()
        update()
    }

    func update() {
        guard let connection = preview.connection else {
            guard !retrying else { return }
            retrying = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.retrying = false
                self?.update()
            }
            return
        }
        if connection.isVideoRotationAngleSupported(0) { connection.videoRotationAngle = 0 }
        var regions: [Int: CGRect] = [:]
        for (slot, box) in boxes.enumerated() where enabled[slot] {
            regions[slot] = preview.metadataOutputRectConverted(fromLayerRect: box)
        }
        camera?.setRegions(regions)
        camera?.toViewRect = { [weak self] rect in
            self?.preview.layerRectConverted(fromMetadataOutputRect: rect) ?? .zero
        }
    }
}

struct CameraPreview: UIViewRepresentable {
    let camera: CameraService
    let boxes: [CGRect]
    let enabled: [Bool]

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.camera = camera
        view.preview.session = camera.session
        view.preview.videoGravity = .resizeAspect
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {
        view.boxes = boxes
        view.enabled = enabled
        view.update()
    }
}
