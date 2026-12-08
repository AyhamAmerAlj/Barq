import SwiftUI
import Security

/// مفتاح الذكاء الاصطناعي يُحفظ في Keychain وليس في الكود
enum Keychain {
    private static func base(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.barq.app",
         kSecAttrAccount as String: account]
    }
    static func read(_ account: String = "gemini") -> String {
        var query = base(account)
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
    static func write(_ value: String, _ account: String = "gemini") {
        SecItemDelete(base(account) as CFDictionary)
        guard !value.isEmpty else { return }
        var query = base(account)
        query[kSecValueData as String] = Data(value.utf8)
        SecItemAdd(query as CFDictionary, nil)
    }
}

enum Recap {
    struct Failure: LocalizedError {
        let errorDescription: String?
    }

    static func summarize(_ lines: [String], game: String, key: String, model: String) async throws -> String {
        let prompt = """
        هذه حوارات من لعبة \(game) بالترتيب الزمني (قد تحتوي أخطاء قراءة).
        لخّص بالعربية ما حدث في القصة في نقاط قصيرة، ثم اذكر المهمة الأخيرة إن وضحت.
        اعتمد على الحوارات فقط ولا تضف أحداثاً من عندك ولا تحرق القصة القادمة.

        \(lines.joined(separator: "\n"))
        """
        return try await generate(prompt, key: key, model: model, timeout: 40)
    }

    static func translate(_ line: String, context: [String], game: String,
                          key: String, model: String) async throws -> String {
        let prompt = """
        أنت مترجم ألعاب فيديو. ترجم السطر الأخير إلى اللهجة العراقية الطبيعية بنفس نبرة المتكلم.
        أرجع الترجمة فقط بدون شرح أو علامات اقتباس.
        اللعبة: \(game)
        حوارات سابقة للسياق:
        \(context.joined(separator: "\n"))
        السطر المطلوب:
        \(line)
        """
        return try await generate(prompt, key: key, model: model, timeout: 3)
    }

    private static func generate(_ prompt: String, key: String, model: String,
                                 timeout: TimeInterval) async throws -> String {
        let path = "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent"
        guard let url = URL(string: path) else { throw Failure(errorDescription: "اسم النموذج غير صحيح") }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        request.httpBody = try JSONSerialization.data(withJSONObject:
            ["contents": [["parts": [["text": prompt]]]]])
        let (data, response) = try await URLSession.shared.data(for: request)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            let message = (json?["error"] as? [String: Any])?["message"] as? String
            throw Failure(errorDescription: message ?? "فشل الطلب")
        }
        let content = (json?["candidates"] as? [[String: Any]])?.first?["content"] as? [String: Any]
        let parts = content?["parts"] as? [[String: Any]] ?? []
        let text = parts.compactMap { $0["text"] as? String }.joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw Failure(errorDescription: "لم يصل رد") }
        return text
    }
}

struct RecapView: View {
    @ObservedObject var model: BarqModel
    @Environment(\.dismiss) private var dismiss
    @State private var key = Keychain.read()
    @AppStorage("aiModel") private var aiModel = "gemini-flash-latest"
    @State private var result = ""
    @State private var loading = false

    var body: some View {
        NavigationStack {
            Form {
                Section("ملخص \(model.profile.name)") {
                    Button(loading ? "جاري التلخيص..." : "شنو صار بالقصة؟ ⚡") { run() }
                        .disabled(loading || key.isEmpty || model.history.isEmpty)
                    if !result.isEmpty { Text(result).textSelection(.enabled) }
                    if model.history.isEmpty { Text("لا توجد حوارات محفوظة لهذه اللعبة بعد") }
                }
                Section("الذكاء الاصطناعي (اختياري)") {
                    SecureField("مفتاح Gemini API", text: $key)
                        .onChange(of: key) { _, value in Keychain.write(value) }
                    TextField("اسم النموذج", text: $aiModel)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Text("المفتاح من Google AI Studio. عند طلب الملخص تُرسل الحوارات إلى Google.")
                        .font(.custom("Cairo", size: 13)).foregroundStyle(.secondary)
                }
                Section("آخر الحوارات (بدون إنترنت)") {
                    ForEach(model.history.prefix(15)) { Text($0.arabic) }
                }
            }
            .navigationTitle("القصة")
            .toolbar { Button("تم") { dismiss() } }
        }
    }

    private func run() {
        loading = true
        let lines = model.history.prefix(150).reversed().map(\.english)
        let game = model.profile.name
        Task {
            do { result = try await Recap.summarize(lines, game: game, key: key, model: aiModel) }
            catch { result = "تعذر التلخيص: \(error.localizedDescription)" }
            loading = false
        }
    }
}
