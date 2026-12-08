import AVFoundation
import SwiftUI
import Vision

final class CameraService: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    var onText: ((String, Date, Int) -> Void)?
    var onQR: ((String) -> Void)?

    private let queue = DispatchQueue(label: "barq.camera")
    private let output = AVCaptureVideoDataOutput()
    // القيم التالية تُقرأ وتُكتب على queue فقط
    private var region = CGRect(x: 0.15, y: 0.65, width: 0.7, height: 0.25)
    private var scanning = true
    private var previous: [UInt8] = []
    private var lastOCR = Date.distantPast

    var scanQR: Bool {
        get { queue.sync { scanning } }
        set { queue.async { self.scanning = newValue } }
    }

    func setRegion(_ r: CGRect) {
        queue.async {
            let clipped = r.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            if !clipped.isEmpty { self.region = clipped }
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

        if scanning {
            guard now.timeIntervalSince(lastOCR) > 0.3 else { return }
            lastOCR = now
            let qr = VNDetectBarcodesRequest()
            qr.symbologies = [.qr]
            try? handler.perform([qr])
            if let code = qr.results?.first?.payloadStringValue, code.hasPrefix("ws://") {
                onQR?(code)
                return
            }
        }

        // لا نقرأ النص إلا إذا تغيرت المنطقة أو مر نصف ثانية
        let current = fingerprint(pixels)
        let changed = previous.count != current.count ||
            zip(previous, current).filter { abs(Int($0) - Int($1)) > 28 }.count > 6
        guard changed || now.timeIntervalSince(lastOCR) > 0.5 else { return }
        previous = current
        lastOCR = now

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US"]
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
        onText?(text, now, Int(Date().timeIntervalSince(now) * 1000))
    }

    /// عينة 64×16 من إضاءة المنطقة المحددة
    private func fingerprint(_ buffer: CVPixelBuffer) -> [UInt8] {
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
    var box = CGRect.zero
    var camera: CameraService?

    override func layoutSubviews() {
        super.layoutSubviews()
        update()
    }

    func update() {
        if let c = preview.connection, c.isVideoRotationAngleSupported(0) { c.videoRotationAngle = 0 }
        guard preview.connection != nil else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.update() }
            return
        }
        camera?.setRegion(preview.metadataOutputRectConverted(fromLayerRect: box))
    }
}

struct CameraPreview: UIViewRepresentable {
    let camera: CameraService
    let box: CGRect

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.camera = camera
        view.preview.session = camera.session
        view.preview.videoGravity = .resizeAspect
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {
        view.box = box
        view.update()
    }
}
