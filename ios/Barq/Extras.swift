import SwiftUI
import Translation

/// وضع التعلم: المس كلمة لترى معناها
struct LearnView: View {
    let entry: Entry
    @ObservedObject var model: BarqModel
    @State private var word = ""
    @State private var showing = false

    private var words: [String] {
        entry.english.split(separator: " ")
            .map { $0.trimmingCharacters(in: .punctuationCharacters) }
            .filter { !$0.isEmpty }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Text(entry.arabic).font(.custom("Cairo", size: 22)).multilineTextAlignment(.center)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 90))], spacing: 10) {
                    ForEach(Array(words.enumerated()), id: \.offset) { _, item in
                        Button(item) {
                            word = item
                            showing = true
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .environment(\.layoutDirection, .leftToRight)
                Button("اسمع الترجمة", systemImage: "speaker.wave.2.fill") { model.say(entry.arabic) }
            }
            .padding()
        }
        .navigationTitle("تعلّم")
        .translationPresentation(isPresented: $showing, text: word)
    }
}

struct GuideView: View {
    let done: () -> Void
    private let pages: [(String, String, String)] = [
        ("tv.fill", "اربط التلفزيون", "افتح BARQ على التلفزيون واسمح بالعرض فوق التطبيقات. خلي الاثنين على نفس الواي فاي."),
        ("qrcode.viewfinder", "امسح الرمز", "اضغط «ابدأ الترجمة» ووجه الكاميرا على رمز QR."),
        ("gamecontroller.fill", "شغّل PS5", "حوّل التلفزيون على HDMI وفعّل Subtitles من إعدادات اللعبة."),
        ("viewfinder", "المعايرة", "ثبّت الموبايل بالعرض، اضغط «معايرة التلفزيون» ثم «تحديد الحوار»."),
        ("waveform", "نص أو صوت", "إذا اللعبة بلا ترجمة مكتوبة، اختر «الصوت» وقرّب الموبايل من السماعة.")
    ]

    var body: some View {
        VStack {
            TabView {
                ForEach(0..<pages.count, id: \.self) { i in
                    VStack(spacing: 18) {
                        Image(systemName: pages[i].0).font(.system(size: 70)).foregroundStyle(.yellow)
                        Text(pages[i].1).font(.custom("Cairo", size: 24)).bold()
                        Text(pages[i].2).multilineTextAlignment(.center).padding(.horizontal, 30)
                    }
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            Button("تمام، نبدأ ⚡", action: done)
                .buttonStyle(.borderedProminent)
                .foregroundStyle(.black)
                .padding()
        }
    }
}
