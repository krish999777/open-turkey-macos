import Foundation
import Darwin

final class ProxyServer {
    private var serverFd: Int32 = -1
    private var running = false
    private let queue = DispatchQueue(label: "com.focusshield.proxy", attributes: .concurrent)
    private let lock = NSLock()

    private var active = false
    private var blockedSites: [String] = []
    private var lastPopupTimeByDomain: [String: TimeInterval] = [:]

    var onBlockedDomainAccessed: ((String) -> Void)?

    func updateRules(active: Bool, blockedSites: [String]) {
        lock.lock()
        self.active = active
        self.blockedSites = blockedSites
        lock.unlock()
    }

    func start(port: UInt16 = HelperIPC.pacPort) {
        guard !running else { return }
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return }

        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")

        let bound = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0, listen(fd, 64) == 0 else {
            close(fd)
            return
        }

        serverFd = fd
        running = true

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            while let self, self.running {
                let clientFd = accept(fd, nil, nil)
                if clientFd < 0 { continue }
                self.queue.async {
                    self.handleConnection(clientFd)
                }
            }
        }
    }

    func stop() {
        running = false
        if serverFd >= 0 {
            close(serverFd)
            serverFd = -1
        }
    }

    private func currentSnapshot() -> (Bool, [String]) {
        lock.lock()
        defer { lock.unlock() }
        return (active, blockedSites)
    }

    private func notifyBlockedIfNeeded(domain: String) {
        let now = Date().timeIntervalSince1970
        lock.lock()
        let last = lastPopupTimeByDomain[domain] ?? 0
        let shouldNotify = (now - last) > 2.5
        if shouldNotify {
            lastPopupTimeByDomain[domain] = now
        }
        lock.unlock()

        if shouldNotify {
            DispatchQueue.main.async { [weak self] in
                self?.onBlockedDomainAccessed?(domain)
            }
        }
    }

    private func handleConnection(_ clientFd: Int32) {
        defer { close(clientFd) }
        var buf = [UInt8](repeating: 0, count: 8192)
        let n = recv(clientFd, &buf, buf.count, 0)
        guard n > 0 else { return }
        let requestText = String(decoding: buf[0..<n], as: UTF8.self)
        guard let firstLine = requestText.components(separatedBy: "\r\n").first else { return }
        let parts = firstLine.split(separator: " ")
        guard parts.count >= 2 else { return }

        let method = String(parts[0]).uppercased()
        let target = String(parts[1])

        if method == "GET" && (target == "/focus.pac" || target.hasPrefix("/focus.pac?")) {
            let pacBody = buildPacScript()
            let response =
                "HTTP/1.1 200 OK\r\n" +
                "Content-Type: application/x-ns-proxy-autoconfig\r\n" +
                "Cache-Control: no-store, max-age=0\r\n" +
                "Content-Length: \(pacBody.utf8.count)\r\n" +
                "Connection: close\r\n\r\n" +
                pacBody
            sendString(response, to: clientFd)
            return
        }

        let (isActive, sites) = currentSnapshot()

        if method == "CONNECT" {
            let host = target.split(separator: ":").first.map(String.init) ?? target
            if isActive, let matched = DomainAndAppDefaults.matchesBlockedDomain(host, blockedSites: sites) {
                notifyBlockedIfNeeded(domain: matched)
                let blockedResp =
                    "HTTP/1.1 403 Forbidden\r\n" +
                    "Content-Type: text/plain\r\n" +
                    "Connection: close\r\n\r\n" +
                    "Focus Mode is On: \(matched) is blocked.\n"
                sendString(blockedResp, to: clientFd)
            } else {
                let directResp = "HTTP/1.1 502 Bad Gateway\r\nConnection: close\r\n\r\n"
                sendString(directResp, to: clientFd)
            }
            return
        }

        // Plain HTTP request to a blocked domain
        if let url = URL(string: target), let host = url.host,
           isActive, let matched = DomainAndAppDefaults.matchesBlockedDomain(host, blockedSites: sites) {
            notifyBlockedIfNeeded(domain: matched)
            let html = """
            <!doctype html>
            <html><head><meta charset="utf-8"><title>Focus Mode is On</title>
            <style>
            body{margin:0;min-height:100vh;display:grid;place-items:center;background:#141d31;color:#f7f5ee;font-family:-apple-system,BlinkMacSystemFont,sans-serif;}
            .card{background:#f7f5ee;color:#1d201f;padding:28px 32px;max-width:420px;border:2px solid #1b2a4a;box-shadow:0 20px 50px rgba(0,0,0,.4);}
            .tag{display:inline-block;background:#c83e2b;color:#fff;font-size:11px;font-weight:700;padding:4px 8px;letter-spacing:.05em;margin-bottom:12px;}
            h1{margin:0 0 8px;font-size:22px;color:#1b2a4a;}
            p{margin:0;font-size:14px;line-height:1.5;color:#4e5351;}
            code{background:#efece2;padding:2px 6px;border:1px solid #cfc9ba;color:#c83e2b;}
            </style></head><body><div class="card"><div class="tag">FOCUS MODE ON</div>
            <h1>Focus Mode is On</h1>
            <p>Access to <code>\(matched)</code> is blocked while Focus Mode is active. Use the FocusShield menu bar app to manage your session.</p>
            </div></body></html>
            """
            let resp =
                "HTTP/1.1 200 OK\r\n" +
                "Content-Type: text/html; charset=utf-8\r\n" +
                "Content-Length: \(html.utf8.count)\r\n" +
                "Connection: close\r\n\r\n" +
                html
            sendString(resp, to: clientFd)
            return
        }

        sendString("HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n", to: clientFd)
    }

    private func buildPacScript() -> String {
        let (isActive, sites) = currentSnapshot()
        guard isActive, !sites.isEmpty else {
            return "function FindProxyForURL(url, host) { return \"DIRECT\"; }\n"
        }
        let checks = sites.map { site -> String in
            let safe = site.replacingOccurrences(of: "\"", with: "")
            return "(host === \"\(safe)\" || dnsDomainIs(host, \".\(safe)\"))"
        }.joined(separator: " || ")
        return """
        function FindProxyForURL(url, host) {
          var h = host.toLowerCase();
          if (h.indexOf("www.") === 0) { h = h.substring(4); }
          if (\(checks)) {
            return "PROXY 127.0.0.1:\(HelperIPC.pacPort)";
          }
          return "DIRECT";
        }
        """
    }

    private func sendString(_ str: String, to fd: Int32) {
        let data = Data(str.utf8)
        data.withUnsafeBytes { ptr in
            if let base = ptr.baseAddress {
                _ = send(fd, base, data.count, 0)
            }
        }
    }
}
