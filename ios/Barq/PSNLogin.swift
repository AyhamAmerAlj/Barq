import SwiftUI
import WebKit

/// تسجيل الدخول على صفحة Sony الرسمية للحصول على Account ID فقط.
/// كلمة السر تُكتب في صفحة Sony ولا يقرأها التطبيق ولا يحفظ الرمز.
/// المعرّفات أدناه هي نفسها المنشورة في مشروع chiaki-ng مفتوح المصدر.
enum PSN {
    static let clientID = "ba495a24-818c-472b-b12d-ff231c1b5745"
    static let clientSecret = "mvaiZkRsAsI1IBkY"
    static let redirect = "https://remoteplay.dl.playstation.net/remoteplay/redirect"
    static let scope = "psn:clientapp referenceDataService:countryConfig.read pushNotification:webSocket.desktop.connect sessionManager:remotePlaySession.system.update"
    static let tokenURL = "https://auth.api.sonyentertainmentnetwork.com/2.0/oauth/token"

    static var loginURL: URL {
        var parts = URLComponents(string: "https://auth.api.sonyentertainmentnetwork.com/2.0/oauth/authorize")!
        let items = ["service_entity": "urn:service-entity:psn", "response_type": "code", "client_id": clientID,
                     "redirect_uri": redirect, "scope": scope, "request_locale": "en_US", "ui": "pr",
                     "service_logo": "ps", "layout_type": "popup", "smcid": "remoteplay", "prompt": "always",
                     "PlatformPrivacyWs1": "minimal"]
        parts.queryItems = items.map { URLQueryItem(name: $0.key, value: $0.value) }
        return parts.url!
    }

    static func accountID(code: String) async throws -> String {
        let auth = "Basic " + Data("\(clientID):\(clientSecret)".utf8).base64EncodedString()
        var form = URLComponents()
        form.queryItems = [URLQueryItem(name: "grant_type", value: "authorization_code"),
                           URLQueryItem(name: "code", value: code),
                           URLQueryItem(name: "scope", value: scope),
                           URLQueryItem(name: "redirect_uri", value: redirect)]
        var request = URLRequest(url: URL(string: tokenURL)!)
        request.httpMethod = "POST"
        request.setValue(auth, forHTTPHeaderField: "Authorization")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data((form.percentEncodedQuery ?? "").utf8)
        let token = try await json(request)["access_token"] as? String
        guard let token else { throw Recap.Failure(errorDescription: "رفضت Sony تسجيل الدخول") }

        var info = URLRequest(url: URL(string: "\(tokenURL)/\(token)")!)
        info.setValue(auth, forHTTPHeaderField: "Authorization")
        guard let text = try await json(info)["user_id"] as? String, let number = Int64(text) else {
            throw Recap.Failure(errorDescription: "لم يصل معرّف الحساب")
        }
        return withUnsafeBytes(of: number.littleEndian) { Data($0) }.base64EncodedString()
    }

    private static func json(_ request: URLRequest) async throws -> [String: Any] {
        let (data, _) = try await URLSession.shared.data(for: request)
        return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
    }
}

struct PSNWeb: UIViewRepresentable {
    let onCode: (String) -> Void

    final class Coordinator: NSObject, WKNavigationDelegate {
        let onCode: (String) -> Void
        init(_ onCode: @escaping (String) -> Void) { self.onCode = onCode }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
            if let url = action.request.url, url.absoluteString.hasPrefix(PSN.redirect),
               let code = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                   .queryItems?.first(where: { $0.name == "code" })?.value {
                decisionHandler(.cancel)
                onCode(code)
            } else {
                decisionHandler(.allow)
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(onCode) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.load(URLRequest(url: PSN.loginURL))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}
}
