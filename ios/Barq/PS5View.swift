import SwiftUI

struct PS5Keys: Codable {
    var ip: String
    var nickname: String
    var registKey: Data
    var rpKey: Data
    var rpKeyType: UInt32
    var mac: Data
}

enum PS5 {
    static func register(ip: String, account: Data, pin: UInt32) -> Result<PS5Keys, Recap.Failure> {
        var host = BQHost()
        let ok = account.withUnsafeBytes { raw in
            bq_register(ip, raw.bindMemory(to: UInt8.self).baseAddress, pin, &host)
        }
        func data<T>(_ value: T) -> Data { withUnsafeBytes(of: value) { Data($0) } }
        func string<T>(_ value: T) -> String { String(decoding: data(value).prefix { $0 != 0 }, as: UTF8.self) }
        guard ok else {
            let message = string(host.error)
            return .failure(Recap.Failure(errorDescription: message.isEmpty ? "البلي رفض أو لم يرد" : message))
        }
        return .success(PS5Keys(ip: ip, nickname: string(host.nickname), registKey: data(host.regist_key),
                                rpKey: data(host.rp_key), rpKeyType: host.rp_key_type, mac: data(host.mac)))
    }
}

struct PS5View: View {
    @AppStorage("ps5IP") private var ip = ""
    @AppStorage("psnAccount") private var account = ""
    @State private var pin = ""
    @State private var message = ""
    @State private var working = false
    @State private var searching = false
    @State private var consoles: [Console] = []
    @State private var showLogin = false
    @State private var saved = Keychain.read("ps5")
    @AppStorage("ps5Enabled") private var enabled = false

    var body: some View {
        Form {
            Section {
                Text("تسويها مرة واحدة. الربط بحساب ثانوي حتى تبقى تلعب بحسابك الأساسي.")
            }
            Section("١. الحساب الثانوي") {
                Text("بالبلي ادخل بحساب ثانوي (مو حساب لعبك)، وسجّل هنا بنفس الحساب الثانوي.")
                Button(account.isEmpty ? "تسجيل الدخول على صفحة Sony" : "تم ✅ تسجيل الدخول من جديد") {
                    showLogin = true
                }
            }
            Section("٢. فعّل اللعب عن بُعد") {
                Text("بالبلي: Settings ← System ← Remote Play ← Enable. فعّله للحسابين، وخلي الآيفون والبلي على نفس الواي فاي.")
                Toggle("فعّلته", isOn: $enabled)
            }
            Section("٣. اختر جهازك واتصل") {
                Button(searching ? "جاري البحث..." : "ابحث عن PS5 🔍") { search() }.disabled(searching)
                ForEach(consoles) { console in
                    Button {
                        ip = console.ip
                    } label: {
                        HStack {
                            Text(console.name + (console.asleep ? " (وضع الراحة)" : ""))
                            Spacer()
                            if ip == console.ip { Image(systemName: "checkmark.circle.fill") }
                        }
                    }
                }
            }
            Section("٤. إقران الجهاز: Remote Play ← Link Device") {
                TextField("8 أرقام", text: $pin).keyboardType(.numberPad)
                Button(working ? "جاري الربط..." : "اربط ⚡") { link() }.disabled(working)
            }
            Section("٥. ارجع لحسابك") {
                Text("من إعدادات الحساب الثانوي اختر الظهور «غير متصل»، ثم بدّل لحسابك الأساسي والعب عادي.")
            }
            Section("٦. شغّل الترجمة") {
                Text("شغّل Subtitles الإنگليزية باللعبة، اختر لعبتك بالرئيسية، اضغط «شاشة PS5»، حوّل التلفزيون على البلي، وخلي التطبيق مفتوح.")
            }
            if !message.isEmpty { Section { Text(message).textSelection(.enabled) } }
            if !saved.isEmpty {
                Section {
                    Text("يوجد بلي مسجل ✅")
                    Button("حذف التسجيل", role: .destructive) {
                        Keychain.write("", "ps5")
                        saved = ""
                    }
                }
            }
            Section {
                DisclosureGroup("إدخال يدوي (إذا ما نفعت الطرق أعلاه)") {
                    TextField("عنوان IP للبلي", text: $ip).keyboardType(.decimalPad)
                    TextField("Account ID", text: $account)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                }
            }
        }
        .navigationTitle("ربط PS5")
        .sheet(isPresented: $showLogin) {
            PSNWeb { code in
                showLogin = false
                message = "جاري جلب معرّف الحساب..."
                Task {
                    do {
                        account = try await PSN.accountID(code: code)
                        message = "تم تسجيل الدخول ✅"
                    } catch {
                        message = "تعذر الدخول: \(error.localizedDescription)"
                    }
                }
            }
        }
    }

    private func search() {
        searching = true
        message = ""
        Task {
            consoles = await Task.detached { Discovery.search() }.value
            searching = false
            if consoles.count == 1 { ip = consoles[0].ip }
            if consoles.isEmpty {
                message = "لم أجد PS5. تأكد أنه شغال وعلى نفس الشبكة، ووافق على إذن الشبكة المحلية ثم أعد البحث"
            }
        }
    }

    private func link() {
        let address = ip.trimmingCharacters(in: .whitespaces)
        // نقبل الأرقام العربية أيضاً
        let digits = pin.compactMap(\.wholeNumberValue).map(String.init).joined()
        guard let id = Data(base64Encoded: account.trimmingCharacters(in: .whitespacesAndNewlines)), id.count == 8 else {
            message = "سجل الدخول أولاً (الخطوة ١)"
            return
        }
        guard !address.isEmpty else {
            message = "اختر البلي أولاً (الخطوة ٢)"
            return
        }
        guard digits.count == 8, let code = UInt32(digits) else {
            message = "الكود لازم 8 أرقام"
            return
        }
        working = true
        message = ""
        Task {
            let result = await Task.detached { PS5.register(ip: address, account: id, pin: code) }.value
            working = false
            switch result {
            case .success(let keys):
                if let json = try? JSONEncoder().encode(keys) {
                    saved = String(decoding: json, as: UTF8.self)
                    Keychain.write(saved, "ps5")
                }
                message = "تم الربط بنجاح مع \(keys.nickname) ✅"
            case .failure(let error):
                message = "فشل الربط: \(error.localizedDescription)"
            }
        }
    }
}
