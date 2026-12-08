import Foundation

final class TVLink {
    var onState: ((Bool) -> Void)?
    var onAck: ((Int) -> Void)?
    private var task: URLSessionWebSocketTask?

    func connect(_ url: URL) {
        disconnect()
        let t = URLSession.shared.webSocketTask(with: url)
        task = t
        t.resume()
        t.sendPing { [weak self] error in
            guard let self, self.task === t else { return }
            self.onState?(error == nil)
        }
        receive(t)
    }

    func disconnect() {
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
    }

    func send(_ object: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else { return }
        task?.send(.string(text)) { _ in }
    }

    private func receive(_ t: URLSessionWebSocketTask) {
        t.receive { [weak self] result in
            guard let self, self.task === t else { return }
            switch result {
            case .success(let message):
                if case .string(let s) = message,
                   let json = try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any],
                   let id = json["ack"] as? Int {
                    self.onAck?(id)
                }
                self.receive(t)
            case .failure:
                self.onState?(false)
            }
        }
    }
}
