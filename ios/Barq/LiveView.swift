import SwiftUI

private let slotColors: [Color] = [.yellow, .cyan, .green]

struct LiveView: View {
    @ObservedObject var model: BarqModel
    let close: () -> Void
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
                HStack(spacing: 8) {
                    Text("بَرق").font(.custom("Cairo", size: 22)).bold().foregroundStyle(.yellow)
                    Text("\(model.profile.name) • \(model.status)")
                        .font(.custom("Cairo", size: 12)).lineLimit(1)
                    Spacer()
                    Button(model.paused ? "استئناف" : "إيقاف") { model.paused.toggle() }
                    Button("إغلاق ✕", action: close)
                }

                HStack(spacing: 8) {
                    Button("معايرة التلفزيون") { model.calibrate() }.disabled(model.detecting)
                    Button("⚡ تحديد الحوار") { model.autoDetect() }.disabled(model.detecting)
                    Button("أعد الجملة") { model.repeatLast() }
                    Button("وضع العاصفة") { withAnimation(.smooth) { cinema = true } }
                    Button("توفير") { saver = true }
                }

                Picker("المصدر", selection: $model.source) {
                    Text("الكتابة").tag("text")
                    Text("الصوت 🎙").tag("voice")
                    Text("تلقائي").tag("auto")
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 320)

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
                        .padding(.horizontal, 18).padding(.vertical, 10)
                        .glass()
                        .id(model.arabic)
                        .transition(.blurReplace)
                }
            }
            .buttonStyle(GlassButton())
            .animation(.smooth(duration: 0.2), value: model.arabic)
            .padding()

            if cinema {
                StormView(model: model) { withAnimation(.smooth) { cinema = false } }
                    .transition(.opacity)
            }

            if saver {
                Color.black.ignoresSafeArea()
                    .overlay(Text("وضع التوفير - المس للرجوع").foregroundStyle(.gray.opacity(0.5)))
                    .onTapGesture { saver = false }
            }
        }
        .onAppear {
            AppDelegate.rotate(.landscapeRight)
            model.beginSession()
        }
        .onDisappear {
            model.endSession()
            AppDelegate.rotate(.portrait)
        }
    }
}
