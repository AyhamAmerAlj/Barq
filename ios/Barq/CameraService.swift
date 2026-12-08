import AVFoundation
import SwiftUI
import Vision

final class CameraService: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    var onText: ((Int, String, Date, Int) -> Void)?
    var onQR: ((String) -> Void)?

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
        session.startRunning()
    }

    func captureOutput(_ o: AVCaptureOutput, didOutput sample: CMSampleBuffer, from c: AVCaptureConnection) {
        guard let pixels = CMSampleBufferGetImageBuffer(sample) else { return }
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
            read(handler, slot: slot, region: region, captured: now)
        }
    }

    private func read(_ handler: VNImageRequestHandler, slot: Int, region: CGRect, captured: Date) {
        let started = Date()
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = [language]
        request.usesLanguageCorrection = true
        request.regionOfInterest = CGRect(x: region.minX, y: 1 - region.maxY,
                                          width: region.width, height: region.height)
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
