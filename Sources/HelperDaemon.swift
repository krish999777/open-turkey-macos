import Foundation
import Darwin

final class HelperDaemon {
    private let hostsPath = "/etc/hosts"
    private let chromePlistPath = "/Library/Managed Preferences/com.google.Chrome.plist"
    private let beginMarker = "# BEGIN FOCUSSHIELD"
    private let endMarker = "# END FOCUSSHIELD"
    private let stateQueue = DispatchQueue(label: "com.focusshield.helper.state")

    struct DaemonState: Codable {
        var active: Bool
        var domains: [String]
        var pacPort: Int
        var mode: String
        var endTime: TimeInterval?
        var masterKeyHash: String?
        var masterKeySalt: String?
    }

    private var currentState = DaemonState(
        active: false,
        domains: [],
        pacPort: Int(HelperIPC.pacPort),
        mode: "until_off",
        endTime: nil,
        masterKeyHash: nil,
        masterKeySalt: nil
    )

    func start() {
        ensureSupportDirectory()
        loadPersistedState()
        if currentState.active {
            applySystemRules(domains: currentState.domains, pacPort: currentState.pacPort)
        }

        // Periodic enforcement while active (covers Wi-Fi <-> Ethernet/VPN changes)
        let timer = DispatchSource.makeTimerSource(queue: stateQueue)
        timer.schedule(deadline: .now() + 15, repeating: 15)
        timer.setEventHandler { [weak self] in
            guard let self, self.currentState.active else { return }
            self.applySystemRules(
                domains: self.currentState.domains,
                pacPort: self.currentState.pacPort
            )
        }
        timer.resume()

        runUnixSocketServer()
    }

    private func ensureSupportDirectory() {
        let dir = "/Library/Application Support/FocusShield"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    }

    private func loadPersistedState() {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: HelperIPC.daemonStatePath)),
              let decoded = try? JSONDecoder().decode(DaemonState.self, from: data) else {
            return
        }
        currentState = decoded
    }

    private func savePersistedState() {
        ensureSupportDirectory()
        guard let data = try? JSONEncoder().encode(currentState) else { return }
        let url = URL(fileURLWithPath: HelperIPC.daemonStatePath)
        try? data.write(to: url, options: .atomic)
        chmod(HelperIPC.daemonStatePath, 0o600)
    }

    private func runUnixSocketServer() {
        unlink(HelperIPC.socketPath)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            fputs("Failed to create UNIX socket\n", stderr)
            exit(1)
        }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(HelperIPC.socketPath.utf8CString)
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: 104) { dest in
                for i in 0..<min(pathBytes.count, 104) {
                    dest[i] = pathBytes[i]
                }
            }
        }

        let bindRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindRes == 0 else {
            fputs("Failed to bind UNIX socket: \(errno)\n", stderr)
            exit(1)
        }

        chmod(HelperIPC.socketPath, 0o666)
        guard listen(fd, 16) == 0 else {
            fputs("Failed to listen on UNIX socket\n", stderr)
            exit(1)
        }

        while true {
            let clientFd = accept(fd, nil, nil)
            if clientFd < 0 { continue }
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.handleClient(clientFd)
            }
        }
    }

    private func handleClient(_ clientFd: Int32) {
        defer { close(clientFd) }
        var buffer = [UInt8](repeating: 0, count: 65536)
        let n = recv(clientFd, &buffer, buffer.count, 0)
        guard n > 0 else { return }
        let data = Data(buffer[0..<n])
        guard let req = try? JSONDecoder().decode(HelperRequest.self, from: data) else {
            sendResponse(HelperResponse(ok: false, error: "Invalid request payload."), to: clientFd)
            return
        }

        let response: HelperResponse = stateQueue.sync {
            switch req.action {
            case "ping":
                return HelperResponse(ok: true, error: nil, version: "1.0.0")

            case "apply_block":
                let domains = (req.domains ?? []).compactMap { DomainAndAppDefaults.normalizeDomain($0) }
                let port = req.pacPort ?? Int(HelperIPC.pacPort)
                currentState = DaemonState(
                    active: true,
                    domains: domains,
                    pacPort: port,
                    mode: req.mode ?? "until_off",
                    endTime: req.endTime,
                    masterKeyHash: req.masterKeyHash ?? currentState.masterKeyHash,
                    masterKeySalt: req.masterKeySalt ?? currentState.masterKeySalt
                )
                savePersistedState()
                applySystemRules(domains: domains, pacPort: port)
                return HelperResponse(ok: true, error: nil, version: "1.0.0")

            case "clear_block":
                // Enforce timed lock on the root daemon itself!
                if currentState.active && currentState.mode == "timed",
                   let end = currentState.endTime,
                   Date().timeIntervalSince1970 < end {
                    let key = req.masterKey ?? ""
                    let verified = CryptoHelper.verifyMasterKey(
                        key,
                        hash: currentState.masterKeyHash,
                        salt: currentState.masterKeySalt
                    )
                    if !verified {
                        return HelperResponse(
                            ok: false,
                            error: "Timer is still locked. Master Key required to disable early."
                        )
                    }
                }
                currentState.active = false
                currentState.endTime = nil
                savePersistedState()
                clearSystemRules()
                return HelperResponse(ok: true, error: nil, version: "1.0.0")

            default:
                return HelperResponse(ok: false, error: "Unknown action.")
            }
        }

        sendResponse(response, to: clientFd)
    }

    private func sendResponse(_ response: HelperResponse, to fd: Int32) {
        guard let data = try? JSONEncoder().encode(response) else { return }
        data.withUnsafeBytes { rawBuf in
            if let base = rawBuf.baseAddress {
                _ = send(fd, base, data.count, 0)
            }
        }
    }

    private func applySystemRules(domains: [String], pacPort: Int) {
        updateHostsFile(with: domains)
        updateNetworkProxy(enabled: true, pacURL: "http://127.0.0.1:\(pacPort)/focus.pac")
        updateChromePolicy(domains: domains)
        flushDNS()
    }

    private func clearSystemRules() {
        updateHostsFile(with: nil)
        updateNetworkProxy(enabled: false, pacURL: nil)
        updateChromePolicy(domains: nil)
        flushDNS()
    }

    private func updateHostsFile(with domains: [String]?) {
        let existing = (try? String(contentsOfFile: hostsPath, encoding: .utf8)) ?? ""
        var lines = existing.components(separatedBy: .newlines)
        var cleaned: [String] = []
        var insideBlock = false
        for line in lines {
            if line.trimmingCharacters(in: .whitespaces) == beginMarker {
                insideBlock = true
                continue
            }
            if line.trimmingCharacters(in: .whitespaces) == endMarker {
                insideBlock = false
                continue
            }
            if !insideBlock {
                cleaned.append(line)
            }
        }
        while let last = cleaned.last, last.isEmpty {
            cleaned.removeLast()
        }

        if let domains, !domains.isEmpty {
            cleaned.append("")
            cleaned.append(beginMarker)
            for domain in domains {
                cleaned.append("0.0.0.0 \(domain)")
                cleaned.append(":: \(domain)")
                if !domain.hasPrefix("www.") {
                    cleaned.append("0.0.0.0 www.\(domain)")
                    cleaned.append(":: www.\(domain)")
                }
            }
            cleaned.append(endMarker)
        }
        lines = cleaned
        let output = lines.joined(separator: "\n") + "\n"
        try? output.write(toFile: hostsPath, atomically: true, encoding: .utf8)
    }

    private func listActiveNetworkServices() -> [String] {
        let result = runCommand("/usr/sbin/networksetup", ["-listallnetworkservices"])
        return result
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("An asterisk") && !$0.hasPrefix("*") }
    }

    private func updateNetworkProxy(enabled: Bool, pacURL: String?) {
        let services = listActiveNetworkServices()
        for service in services {
            if enabled, let pacURL {
                _ = runCommand("/usr/sbin/networksetup", ["-setautoproxyurl", service, pacURL])
                _ = runCommand("/usr/sbin/networksetup", ["-setautoproxystate", service, "on"])
            } else {
                _ = runCommand("/usr/sbin/networksetup", ["-setautoproxystate", service, "off"])
            }
        }
    }

    private func updateChromePolicy(domains: [String]?) {
        let dir = "/Library/Managed Preferences"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)

        var dict: [String: Any] = [:]
        if let data = try? Data(contentsOf: URL(fileURLWithPath: chromePlistPath)),
           let existing = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
            dict = existing
        }

        if let domains, !domains.isEmpty {
            var blocklist: [String] = []
            for domain in domains {
                blocklist.append(domain)
                blocklist.append("*.\(domain)")
            }
            dict["URLBlocklist"] = blocklist
            dict["DnsOverHttpsMode"] = "off"
        } else {
            dict.removeValue(forKey: "URLBlocklist")
            dict.removeValue(forKey: "DnsOverHttpsMode")
        }

        if dict.isEmpty {
            try? FileManager.default.removeItem(atPath: chromePlistPath)
        } else if let plistData = try? PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0) {
            try? plistData.write(to: URL(fileURLWithPath: chromePlistPath), options: .atomic)
            chmod(chromePlistPath, 0o644)
        }
    }

    private func flushDNS() {
        _ = runCommand("/usr/bin/dscacheutil", ["-flushcache"])
        _ = runCommand("/usr/bin/killall", ["-HUP", "mDNSResponder"])
    }

    @discardableResult
    private func runCommand(_ launchPath: String, _ arguments: [String]) -> String {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: launchPath)
        task.arguments = arguments
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = Pipe()
        do {
            try task.run()
            task.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8) ?? ""
        } catch {
            return ""
        }
    }
}

@main
struct HelperMain {
    static func main() {
        let daemon = HelperDaemon()
        daemon.start()
    }
}
