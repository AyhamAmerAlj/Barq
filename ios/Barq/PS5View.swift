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
    @State private var account = ""
    @State private var pin = ""
    @State private var message = ""
    @State private var working = false
    @State private var saved = Keychain.read("ps5")

    var body: some View {
        Form {
            Section("من البلي: Settings ← System ← Remote Play") {
                TextField("عنوان IP للبلي", text: $ip).keyboardType(.decimalPad)
                TextField("Account ID (يبدو مثل AbCdEfGhIjk=)", text: $account)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                TextField("كود Link Device (8 أرقام)", text: $pin).keyboardType(.numberPad)
                Button(working ? "جاري الربط..." : "اربط ⚡") { link() }.disabled(working)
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
                Text("تجريبي. هذه المرحلة تختبر التسجيل فقط، وعرض صورة البلي يأتي بعدها.")
            }
        }
        .navigationTitle("ربط PS5")
    }

    private func link() {
        let address = ip.trimmingCharacters(in: .whitespaces)
        guard !address.isEmpty,
              let id = Data(base64Encoded: account.trimmingCharacters(in: .whitespacesAndNewlines)), id.count == 8,
              pin.count == 8, let code = UInt32(pin) else {
            message = "تأكد: IP، ومعرّف الحساب (12 حرفاً ينتهي غالباً بـ =)، وكود من 8 أرقام بأرقام إنگليزية"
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
