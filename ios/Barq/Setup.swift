import SwiftUI
import Translation

struct TVLinkView: View {
    @ObservedObject var model: BarqModel
    @State private var tvs: [Console] = []
    @State private var selected = ""
    @State private var code = ""
    @State private var searching = false
    @State private var message = ""

    var body: some View {
        Form {
            Section("١. افتح BARQ على التلفزيون") {
                Button(searching ? "جاري البحث..." : "ابحث عن التلفزيون 🔍") { search() }.disabled(searching)
                ForEach(tvs) { tv in
                    Button { selected = tv.ip } label: {
                        HStack {
                            Text(tv.name)
                            Spacer()
                            if selected == tv.ip { Image(systemName: "checkmark.circle.fill") }
                        }
                    }
                }
            }
            Section("٢. اكتب الرمز الظاهر على التلفزيون") {
                TextField("6 أرقام", text: $code).keyboardType(.numberPad)
                Button("اربط ⚡") {
                    let digits = code.compactMap(\.wholeNumberValue).map(String.init).joined()
                    if selected.isEmpty || digits.count != 6 {
                        message = "اختر التلفزيون واكتب 6 أرقام"
                    } else {
                        message = ""
                        model.connectTV(ip: selected, code: digits)
                    }
                }
            }
            Section {
                Text(model.tvConnected ? "متصل بالتلفزيون ✅" : model.status)
                if !message.isEmpty { Text(message) }
                Button("إرسال جملة تجريبية") { model.sendTest() }.disabled(!model.tvConnected)
            }
        }
        .navigationTitle("ربط التلفزيون")
    }

    private func search() {
        searching = true
        message = ""
        Task {
            tvs = await Task.detached { Discovery.findTVs() }.value
            searching = false
            if tvs.count == 1 { selected = tvs[0].ip }
            if tvs.isEmpty { message = "لم أجد التلفزيون. تأكد أن BARQ مفتوح عليه ونفس الواي فاي" }
        }
    }
}

struct CheckView: View {
    @ObservedObject var model: BarqModel
    @State private var network = "..."
    @State private var console = "..."
    @State private var language = "..."

    var body: some View {
        Form {
            Section("الفحص") {
                LabeledContent("الشبكة", value: network)
                LabeledContent("البلي", value: console)
                LabeledContent("التلفزيون", value: model.tvConnected ? "✅ متصل" : "❌ غير متصل")
                LabeledContent("لغة الترجمة", value: language)
            }
            Section("آخر قراءة") {
                Text(model.english.isEmpty ? "لم يُقرأ نص بعد" : model.english)
                LabeledContent("القراءة (ms)", value: "\(model.ocrMs)")
                LabeledContent("الترجمة (ms)", value: "\(model.translateMs)")
                LabeledContent("حتى التلفزيون (ms)", value: "\(model.totalMs)")
            }
            Section {
                Button("إعادة الفحص") { Task { await run() } }
                Button("إرسال جملة تجريبية") { model.sendTest() }.disabled(!model.tvConnected)
            }
        }
        .navigationTitle("شاشة الفحص")
        .task { await run() }
    }

    private func run() async {
        console = "..."
        network = Discovery.localPrefix() == nil ? "❌ لا يوجد واي فاي" : "✅ واي فاي"
        let status = await LanguageAvailability().status(
            from: Locale.Language(identifier: String(model.language.prefix(2))),
            to: Locale.Language(identifier: "ar"))
        switch status {
        case .installed: language = "✅ منزلة"
        case .supported: language = "⚠️ تحتاج تنزيل"
        default: language = "❌ غير مدعومة"
        }
        let registered = !Keychain.read("ps5").isEmpty
        let found = await Task.detached { Discovery.search() }.value
        if let first = found.first {
            console = (registered ? "✅ مسجل" : "⚠️ غير مسجل") + (first.asleep ? "، نائم" : "، شغال")
        } else {
            console = registered ? "⚠️ مسجل لكن لم أجده" : "❌ لم أجده"
        }
    }
}
