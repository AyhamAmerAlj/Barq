import SwiftUI

/// شاشة ترجمة سينمائية: غيوم متحركة وومضة برق مع كل جملة جديدة
struct StormView: View {
    @ObservedObject var model: BarqModel
    let close: () -> Void
    @State private var drift = false
    @State private var flash = 0.0

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.04, green: 0.08, blue: 0.22), .black],
                           startPoint: .top, endPoint: .bottom)
            ForEach(0..<5, id: \.self) { i in
                Image(systemName: "cloud.fill")
                    .font(.system(size: CGFloat(90 + i * 25)))
                    .foregroundStyle(.white.opacity(0.07))
                    .blur(radius: 6)
                    .offset(x: CGFloat(i - 2) * 150 + (drift ? 60 : -60), y: CGFloat(-110 + (i % 2) * 40))
            }
            Color.white.opacity(flash)
            Image(systemName: "bolt.fill")
                .font(.system(size: 70))
                .foregroundStyle(.yellow)
                .shadow(color: .yellow, radius: 20)
                .opacity(0.25 + flash * 4)
                .offset(y: -100)
            VStack(spacing: 14) {
                Text(model.arabic.isEmpty ? "بانتظار الحوار..." : model.arabic)
                    .font(.custom("Cairo", size: 34)).bold()
                    .minimumScaleFactor(0.5)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white)
                if !model.arabic.isEmpty {
                    Text(model.english).font(.custom("Cairo", size: 13)).foregroundStyle(.white.opacity(0.5))
                }
            }
            .padding(40)
            .offset(y: 40)
        }
        .ignoresSafeArea()
        .onTapGesture(perform: close)
        .onAppear {
            withAnimation(.easeInOut(duration: 9).repeatForever(autoreverses: true)) { drift = true }
        }
        .onChange(of: model.arabic) { _, new in
            guard !new.isEmpty else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            flash = 0.18
            withAnimation(.easeOut(duration: 0.5)) { flash = 0 }
        }
    }
}
