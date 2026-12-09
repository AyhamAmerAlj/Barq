import AVFoundation
import SwiftUI
import VideoToolbox

/// يفك ترميز H.264 (بصيغة Annex-B) إلى صور
final class H264Decoder {
    var onFrame: ((CVPixelBuffer) -> Void)?
    private var sps: [UInt8] = []
    private var pps: [UInt8] = []
    private var format: CMVideoFormatDescription?
    private var session: VTDecompressionSession?

    func decode(_ bytes: [UInt8]) {
        var starts: [(code: Int, payload: Int)] = []
        var i = 0
        while i + 2 < bytes.count {
            if bytes[i] == 0, bytes[i + 1] == 0, bytes[i + 2] == 1 {
                let code = (i > 0 && bytes[i - 1] == 0) ? i - 1 : i
                starts.append((code, i + 3))
                i += 3
            } else {
                i += 1
            }
        }
        var frame: [UInt8] = []
        for (n, start) in starts.enumerated() {
            let end = n + 1 < starts.count ? starts[n + 1].code : bytes.count
            guard start.payload < end else { continue }
            let unit = Array(bytes[start.payload..<end])
            switch unit[0] & 0x1F {
            case 7: if unit != sps { sps = unit; reset() }
            case 8: if unit != pps { pps = unit; reset() }
            case 1, 5:
                var length = UInt32(unit.count).bigEndian
                withUnsafeBytes(of: &length) { frame.append(contentsOf: $0) }
                frame.append(contentsOf: unit)
            default: break
            }
        }
        if !frame.isEmpty { submit(frame) }
    }

    private func reset() {
        if let session { VTDecompressionSessionInvalidate(session) }
        session = nil
        format = nil
    }

    private func prepare() -> Bool {
        if session != nil { return true }
        guard !sps.isEmpty, !pps.isEmpty else { return false }
        sps.withUnsafeBufferPointer { s in
            pps.withUnsafeBufferPointer { p in
                let pointers = [s.baseAddress!, p.baseAddress!]
                let sizes = [s.count, p.count]
                CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: nil, parameterSetCount: 2, parameterSetPointers: pointers,
                    parameterSetSizes: sizes, nalUnitHeaderLength: 4, formatDescriptionOut: &format)
            }
        }
        guard let format else { return false }
        let attributes = [kCVPixelBufferPixelFormatTypeKey as String:
                            kCVPixelFormatType_420YpCbCr8BiPlanarFullRange] as CFDictionary
        VTDecompressionSessionCreate(allocator: nil, formatDescription: format, decoderSpecification: nil,
                                     imageBufferAttributes: attributes, outputCallback: nil,
                                     decompressionSessionOut: &session)
        return session != nil
    }

    private func submit(_ frame: [UInt8]) {
        guard prepare(), let session else { return }
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: frame.count,
                                           blockAllocator: nil, customBlockSource: nil, offsetToData: 0,
                                           dataLength: frame.count, flags: kCMBlockBufferAssureMemoryNowFlag,
                                           blockBufferOut: &block)
        guard let block else { return }
        frame.withUnsafeBytes { raw in
            _ = CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: block,
                                              offsetIntoDestination: 0, dataLength: frame.count)
        }
        var sample: CMSampleBuffer?
        var size = frame.count
        CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: format,
                                  sampleCount: 1, sampleTimingEntryCount: 0, sampleTimingArray: nil,
                                  sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample)
        guard let sample else { return }
        VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample, flags: [], infoFlagsOut: nil) {
            [weak self] status, _, image, _, _ in
            if status == noErr, let image { self?.onFrame?(image) }
        }
    }
}

final class PS5Stream: ObservableObject {
    @Published var status = "جاري الاتصال بالبلي..."
    let layer = AVSampleBufferDisplayLayer()
    var onFrame: ((CVPixelBuffer) -> Void)?
    private let decoder = H264Decoder()
    private var handle: UnsafeMutableRawPointer?
    private var pending: Task<Void, Never>?

    /// يبحث عن البلي (قد يتغير عنوانه) ويوقظه إن كان نائماً ثم يتصل
    func start() {
        guard handle == nil, pending == nil else { return }
        guard var keys = try? JSONDecoder().decode(PS5Keys.self, from: Data(Keychain.read("ps5").utf8)) else {
            status = "اربط البلي أولاً من الإعدادات"
            return
        }
        status = "أبحث عن البلي..."
        pending = Task { @MainActor [weak self] in
            for attempt in 0..<7 {
                let found = await Task.detached { Discovery.search() }.value
                if Task.isCancelled { return }
                guard let console = found.first(where: { $0.ip == keys.ip })
                        ?? (found.count == 1 ? found.first : nil) else { break }
                keys.ip = console.ip
                if !console.asleep { break }
                self?.status = "البلي نائم، أوقظه..."
                if attempt < 3 { Discovery.wake(ip: console.ip, registKey: keys.registKey) }
                try? await Task.sleep(for: .seconds(3))
                if Task.isCancelled { return }
            }
            self?.pending = nil
            self?.connect(keys)
        }
    }

    private func connect(_ keys: PS5Keys) {
        status = "جاري الاتصال بالبلي..."
        decoder.onFrame = { [weak self] image in
            self?.show(image)
            self?.onFrame?(image)
        }
        let user = Unmanaged.passUnretained(self).toOpaque()
        handle = keys.registKey.withUnsafeBytes { regist in
            keys.rpKey.withUnsafeBytes { rp in
                bq_stream_start(keys.ip,
                    regist.bindMemory(to: UInt8.self).baseAddress,
                    rp.bindMemory(to: UInt8.self).baseAddress,
                    { data, size, user in
                        guard let data, let user else { return }
                        let me = Unmanaged<PS5Stream>.fromOpaque(user).takeUnretainedValue()
                        me.decoder.decode(Array(UnsafeBufferPointer(start: data, count: size)))
                    },
                    { _, message, user in
                        guard let user else { return }
                        let me = Unmanaged<PS5Stream>.fromOpaque(user).takeUnretainedValue()
                        let text = message.map { String(cString: $0) } ?? ""
                        DispatchQueue.main.async { me.status = text }
                    },
                    user)
            }
        }
        if handle == nil { status = "تعذر بدء الاتصال، تأكد من IP وأن البلي شغال" }
    }

    func stop() {
        pending?.cancel()
        pending = nil
        // الإيقاف ينتظر خيوط المكتبة قبل تحرير الكائن
        if let handle { bq_stream_stop(handle) }
        handle = nil
    }

    private func show(_ image: CVPixelBuffer) {
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: image,
                                                     formatDescriptionOut: &format)
        guard let format else { return }
        var timing = CMSampleTimingInfo(duration: .invalid,
                                        presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: image, formatDescription: format,
                                                 sampleTiming: &timing, sampleBufferOut: &sample)
        guard let sample else { return }
        if let list = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           CFArrayGetCount(list) > 0 {
            let first = unsafeBitCast(CFArrayGetValueAtIndex(list, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(first,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        if layer.sampleBufferRenderer.status == .failed { layer.sampleBufferRenderer.flush() }
        layer.sampleBufferRenderer.enqueue(sample)
    }
}

final class StreamLayerView: UIView {
    var video: AVSampleBufferDisplayLayer? {
        didSet {
            guard let video else { return }
            video.videoGravity = .resizeAspect
            layer.addSublayer(video)
        }
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        video?.frame = bounds
    }
}

struct StreamVideo: UIViewRepresentable {
    let layer: AVSampleBufferDisplayLayer
    func makeUIView(context: Context) -> StreamLayerView {
        let view = StreamLayerView()
        view.video = layer
        return view
    }
    func updateUIView(_ view: StreamLayerView, context: Context) {}
}

/// شاشة البلي: المس واسحب لتحديد مكان الحوار
struct StreamView: View {
    @ObservedObject var model: BarqModel
    let close: () -> Void
    @StateObject private var stream = PS5Stream()
    @Environment(\.scenePhase) private var phase
    @State private var drag: CGRect?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            GeometryReader { geo in
                let r = drag ?? model.streamBox
                ZStack(alignment: .topLeading) {
                    StreamVideo(layer: stream.layer)
                    Rectangle()
                        .stroke(.yellow.opacity(0.7), lineWidth: 1)
                        .frame(width: r.width * geo.size.width, height: r.height * geo.size.height)
                        .offset(x: r.minX * geo.size.width, y: r.minY * geo.size.height)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 10)
                    .onChanged { v in
                        let w = max(geo.size.width, 1), h = max(geo.size.height, 1)
                        drag = CGRect(x: min(v.startLocation.x, v.location.x) / w,
                                      y: min(v.startLocation.y, v.location.y) / h,
                                      width: abs(v.location.x - v.startLocation.x) / w,
                                      height: abs(v.location.y - v.startLocation.y) / h)
                            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
                    }
                    .onEnded { _ in
                        if let d = drag, d.width > 0.1, d.height > 0.04 { model.streamBox = d }
                        drag = nil
                    })
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .environment(\.layoutDirection, .leftToRight)

            VStack {
                HStack {
                    Text(stream.status).font(.custom("Cairo", size: 12)).lineLimit(2)
                    Spacer()
                    Button("⚡ تحديد الحوار") { model.autoDetect() }
                        .buttonStyle(GlassButton()).disabled(model.detecting)
                    Button("إعادة الاتصال") {
                        stream.stop()
                        stream.status = "جاري الاتصال بالبلي..."
                        stream.start()
                    }
                    .buttonStyle(GlassButton())
                    Button(model.paused ? "استئناف" : "إيقاف") { model.paused.toggle() }
                        .buttonStyle(GlassButton())
                    Button("إغلاق ✕", action: close).buttonStyle(GlassButton())
                }
                Spacer()
                if !model.arabic.isEmpty {
                    Text(model.arabic)
                        .font(.custom("Cairo", size: 18))
                        .multilineTextAlignment(.center)
                        .padding(8)
                        .glass()
                }
            }
            .padding()
        }
        .onAppear {
            AppDelegate.rotate(.landscapeRight)
            let camera = model.camera
            stream.onFrame = { camera.feed($0) }
            model.beginStream()
            stream.start()
        }
        .onDisappear {
            stream.stop()
            model.endStream()
            AppDelegate.rotate(.portrait)
        }
        .onChange(of: phase) { _, new in
            if new == .background { close() }
        }
    }
}
