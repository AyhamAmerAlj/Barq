import SwiftUI
import PhotosUI

struct HomeView: View {
    @ObservedObject var model: BarqModel
    let startPS5: () -> Void
    let start: () -> Void
    @State private var showRecap = false
    @AppStorage("userName") private var name = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    VStack(spacing: 8) {
                        Image(systemName: "cloud.bolt.fill")
                            .font(.system(size: 64))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, .yellow)
                        Text(name.isEmpty ? "أهلاً بيك" : "أهلاً \(name)")
                            .font(.custom("Cairo", size: 24)).bold()
                        Text(model.status).font(.custom("Cairo", size: 13)).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 24)

                    Button(action: start) {
                        Text("ابدأ الترجمة ⚡")
                            .font(.custom("Cairo", size: 22)).bold()
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .background(.yellow, in: Capsule())
                    }

                    NavigationLink { TVLinkView(model: model) } label: {
                        Label(model.tvConnected ? "التلفزيون متصل ✅" : "اربط التلفزيون", systemImage: "tv")
                            .frame(maxWidth: .infinity)
                            .padding()
                    }
                    .glass()

                    NavigationLink { PS5View() } label: {
                        Label("اربط جهاز اللعب", systemImage: "link")
                            .frame(maxWidth: .infinity)
                            .padding()
                    }
                    .glass()

                    Button(action: startPS5) {
                        Label("شاشة PS5 بدون كاميرا", systemImage: "play.tv.fill")
                            .frame(maxWidth: .infinity)
                            .padding()
                    }
                    .glass()

                    HStack {
                        Label("اللعبة", systemImage: "gamecontroller.fill")
                        Spacer()
                        Picker("اللعبة", selection: $model.current) {
                            ForEach(Array(model.profiles.enumerated()), id: \.element.id) { i, p in
                                Text(p.name).tag(i)
                            }
                        }
                    }
                    .padding()
                    .glass()

                    Picker("مصدر الترجمة", selection: $model.source) {
                        Text("الكتابة").tag("text")
                        Text("الصوت").tag("voice")
                        Text("تلقائي").tag("auto")
                    }
                    .pickerStyle(.segmented)

                    VStack(alignment: .leading) {
                        Toggle("ترجمة عراقية بالذكاء الاصطناعي", isOn: $model.iraqi)
                        Text("تحتاج مفتاح Gemini من شاشة القصة، وترسل نص الحوار إلى Google")
                            .font(.custom("Cairo", size: 11)).foregroundStyle(.secondary)
                    }
                    .padding()
                    .glass()

                    Button { showRecap = true } label: {
                        Label("شنو صار بالقصة؟", systemImage: "book.fill")
                            .frame(maxWidth: .infinity)
                            .padding()
                    }
                    .glass()

                    Text("عند البدء اقلب الموبايل بالعرض ووجّهه على التلفزيون")
                        .font(.custom("Cairo", size: 12)).foregroundStyle(.secondary)
                }
                .padding()
            }
            .background(LinearGradient(colors: [Color(hex: "#0B1538"), .black],
                                       startPoint: .top, endPoint: .bottom).ignoresSafeArea())
            .navigationTitle("BARQ | بَـرق")
            .sheet(isPresented: $showRecap) {
                RecapView(model: model).environment(\.layoutDirection, .rightToLeft)
            }
        }
    }
}

/// ملف شخصي محلي: لا حساب ولا خادم
struct ProfileView: View {
    @ObservedObject var model: BarqModel
    @AppStorage("userName") private var name = ""
    @AppStorage("avatar") private var avatar = Data()
    @State private var picked: PhotosPickerItem?
    @AppStorage("seenGuide") private var seenGuide = true

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 10) {
                        Group {
                            if let image = UIImage(data: avatar) {
                                Image(uiImage: image).resizable().scaledToFill()
                            } else {
                                Image(systemName: "person.crop.circle.fill").resizable()
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(width: 100, height: 100)
                        .clipShape(Circle())
                        PhotosPicker("تغيير الصورة", selection: $picked, matching: .images)
                    }
                    .frame(maxWidth: .infinity)
                    TextField("اسمك", text: $name)
                }
                Section {
                    Button("عرض شرح الاستخدام") { seenGuide = false }
                }
                Section("إحصائياتك") {
                    LabeledContent("حوارات مترجمة", value: "\(model.totalLines)")
                    LabeledContent("دقائق اللعب مع بَرق", value: "\(Int(model.totalSeconds / 60))")
                    LabeledContent("الألعاب", value: "\(model.profiles.count)")
                    LabeledContent("الجمل المفضلة", value: "\(model.favorites.count)")
                }
            }
            .navigationTitle("حسابي")
            .onChange(of: picked) { _, item in
                Task {
                    guard let data = try? await item?.loadTransferable(type: Data.self),
                          let image = UIImage(data: data),
                          let small = await image.byPreparingThumbnail(ofSize: CGSize(
                            width: 300, height: 300 * image.size.height / max(image.size.width, 1))),
                          let jpeg = small.jpegData(compressionQuality: 0.8) else { return }
                    avatar = jpeg
                }
            }
        }
    }
}
