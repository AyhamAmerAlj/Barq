import Foundation

struct Console: Identifiable, Hashable {
    var id: String { ip }
    let ip: String
    let name: String
    let asleep: Bool
}

/// يبحث عن PS5 في الشبكة. نرسل لكل عنوان على حدة لأن البث العام يحتاج إذناً خاصاً من Apple
enum Discovery {
    static func localPrefix() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        var pointer = list
        while let item = pointer {
            let interface = item.pointee
            pointer = interface.ifa_next
            guard let address = interface.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  String(cString: interface.ifa_name) == "en0" else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count),
                        nil, 0, NI_NUMERICHOST)
            let ip = String(cString: host)
            return ip.split(separator: ".").dropLast().joined(separator: ".")
        }
        return nil
    }

    /// يوقظ البلي من وضع الراحة باستخدام مفتاح التسجيل
    static func wake(ip: String, registKey: Data) {
        let hex = String(decoding: registKey.prefix { $0 != 0 }, as: UTF8.self)
        guard let credential = UInt64(hex, radix: 16) else { return }
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return }
        defer { close(fd) }
        let text = "WAKEUP * HTTP/1.1\nclient-type:vr\nauth-type:R\nmodel:w\napp-type:r\n"
            + "user-credential:\(credential)\ndevice-discovery-protocol-version:00030010\n"
        let message = Array(text.utf8) + [0]
        var target = sockaddr_in()
        target.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        target.sin_family = sa_family_t(AF_INET)
        target.sin_port = UInt16(9302).bigEndian
        inet_pton(AF_INET, ip, &target.sin_addr)
        withUnsafePointer(to: &target) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                _ = sendto(fd, message, message.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
    }

    /// يبحث عن تلفزيونات BARQ في الشبكة
    static func findTVs() -> [Console] {
        guard let prefix = localPrefix() else { return [] }
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return [] }
        defer { close(fd) }
        var timeout = timeval(tv_sec: 0, tv_usec: 300_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        let message = Array("BARQ?".utf8)
        for last in 1...254 {
            var target = sockaddr_in()
            target.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            target.sin_family = sa_family_t(AF_INET)
            target.sin_port = UInt16(8766).bigEndian
            inet_pton(AF_INET, "\(prefix).\(last)", &target.sin_addr)
            withUnsafePointer(to: &target) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    _ = sendto(fd, message, message.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        var found: [String: Console] = [:]
        let end = Date().addingTimeInterval(3)
        while Date() < end {
            var buffer = [UInt8](repeating: 0, count: 128)
            var from = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let count = withUnsafeMutablePointer(to: &from) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    recvfrom(fd, &buffer, buffer.count, 0, $0, &length)
                }
            }
            guard count > 0 else { continue }
            let reply = String(decoding: buffer[0..<count], as: UTF8.self)
            guard reply.hasPrefix("BARQ:") else { continue }
            var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            inet_ntop(AF_INET, &from.sin_addr, &text, socklen_t(INET_ADDRSTRLEN))
            let ip = String(cString: text)
            found[ip] = Console(ip: ip, name: String(reply.dropFirst(5)), asleep: false)
        }
        return found.values.sorted { $0.ip < $1.ip }
    }

    static func search() -> [Console] {
        guard let prefix = localPrefix() else { return [] }
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return [] }
        defer { close(fd) }
        var timeout = timeval(tv_sec: 0, tv_usec: 300_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        let message = Array("SRCH * HTTP/1.1\ndevice-discovery-protocol-version:00030010\n".utf8) + [0]

        func sendAll() {
            for last in 1...254 {
                var target = sockaddr_in()
                target.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                target.sin_family = sa_family_t(AF_INET)
                target.sin_port = UInt16(9302).bigEndian
                inet_pton(AF_INET, "\(prefix).\(last)", &target.sin_addr)
                withUnsafePointer(to: &target) { pointer in
                    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        _ = sendto(fd, message, message.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
        }

        var found: [String: Console] = [:]
        let end = Date().addingTimeInterval(4)
        var resend = Date.distantPast
        var sends = 0
        while Date() < end {
            if sends < 3, Date().timeIntervalSince(resend) > 1 {
                sendAll()
                resend = Date()
                sends += 1
            }
            var buffer = [UInt8](repeating: 0, count: 1024)
            var from = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let count = withUnsafeMutablePointer(to: &from) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    recvfrom(fd, &buffer, buffer.count, 0, $0, &length)
                }
            }
            guard count > 0 else { continue }
            let reply = String(decoding: buffer[0..<count], as: UTF8.self)
            guard reply.hasPrefix("HTTP/1.1"), reply.contains("host-type:PS5") else { continue }
            var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            inet_ntop(AF_INET, &from.sin_addr, &text, socklen_t(INET_ADDRSTRLEN))
            let ip = String(cString: text)
            let name = reply.split(whereSeparator: \.isNewline)
                .first { $0.hasPrefix("host-name:") }?.dropFirst("host-name:".count)
            found[ip] = Console(ip: ip, name: name.map(String.init) ?? "PS5",
                                asleep: reply.hasPrefix("HTTP/1.1 620"))
        }
        return found.values.sorted { $0.ip < $1.ip }
    }
}
