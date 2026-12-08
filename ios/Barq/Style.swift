import SwiftUI

extension View {
    /// زجاج سائل على iOS 26، ومادة شفافة على الأقدم
    @ViewBuilder func glass(_ radius: CGFloat = 18) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular.interactive(), in: .rect(cornerRadius: radius))
        } else {
            background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: radius))
        }
    }
}

struct GlassButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.custom("Cairo", size: 14))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .glass()
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .animation(.spring(duration: 0.25, bounce: 0.4), value: configuration.isPressed)
    }
}

extension Color {
    init(hex: String) {
        let value = UInt32(hex.dropFirst(), radix: 16) ?? 0xFFFFFF
        self.init(red: Double((value >> 16) & 255) / 255,
                  green: Double((value >> 8) & 255) / 255,
                  blue: Double(value & 255) / 255)
    }

    var hex: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        let clamp = { (v: CGFloat) -> Int in Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", clamp(r), clamp(g), clamp(b))
    }
}

struct Splash: View {
    @State private var strike = false
    var body: some View {
        ZStack {
            Color(red: 0.04, green: 0.08, blue: 0.22)
            VStack {
                Image(systemName: "cloud.bolt.fill")
                    .font(.system(size: 90))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .yellow)
                    .shadow(color: .yellow.opacity(strike ? 0.9 : 0), radius: 30)
                    .scaleEffect(strike ? 1 : 0.7)
                Text("بَرق | BARQ").font(.custom("Cairo", size: 30)).bold().foregroundStyle(.white)
            }
        }
        .ignoresSafeArea()
        .onAppear { withAnimation(.spring(duration: 0.7, bounce: 0.5)) { strike = true } }
    }
}

/// معاينة مصغرة للتلفزيون: اسحب كل ترجمة إلى مكانها
struct LayoutEditor: View {
    @ObservedObject var model: BarqModel

    var body: some View {
        GeometryReader { geo in
            ZStack {
                RoundedRectangle(cornerRadius: 12).fill(Color.black)
                ForEach(0..<3, id: \.self) { slot in
                    Text(slotNames[slot])
                        .font(.custom("Cairo", size: slot == 0 ? 16 : 12))
                        .bold(model.bold)
                        .foregroundStyle(Color(hex: model.colorHex))
                        .shadow(color: .black, radius: model.shadow ? 3 : 0)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Color(hex: model.backgroundHex).opacity(model.background),
                                    in: RoundedRectangle(cornerRadius: model.corner / 2))
                        .overlay(RoundedRectangle(cornerRadius: model.corner / 2).stroke(.gray.opacity(0.5)))
                        .position(x: model.places[slot].x * geo.size.width,
                                  y: model.places[slot].y * geo.size.height)
                        .gesture(DragGesture(coordinateSpace: .named("tv")).onChanged { v in
                            model.places[slot] = CGPoint(
                                x: min(max(v.location.x / geo.size.width, 0.05), 0.95),
                                y: min(max(v.location.y / geo.size.height, 0.05), 0.95))
                        })
                }
            }
            .coordinateSpace(.named("tv"))
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .environment(\.layoutDirection, .leftToRight)
    }
}
