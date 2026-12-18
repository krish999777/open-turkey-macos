import Foundation
import Darwin

final class HelperManager {
    func sendRequest(_ request: HelperRequest) -> HelperResponse {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            return HelperResponse(ok: false, error: "Could not open IPC socket.")
        }
        defer { close(fd) }

        var timeout = timeval(tv_sec: 4, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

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

        let conn = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard conn == 0 else {
            return HelperResponse(ok: false, error: "System Website Blocker service is not installed or running.")
        }

        guard let payload = try? JSONEncoder().encode(request) else {
            return HelperResponse(ok: false, error: "Failed to encode helper request.")
        }

        let sent = payload.withUnsafeBytes { raw -> Int in
            guard let base = raw.baseAddress else { return -1 }
            return send(fd, base, payload.count, 0)
        }
        guard sent >= 0 else {
            return HelperResponse(ok: false, error: "Failed to send request to helper.")
        }

        var buffer = [UInt8](repeating: 0, count: 8192)
        let n = recv(fd, &buffer, buffer.count, 0)
        guard n > 0 else {
            return HelperResponse(ok: false, error: "No response from system helper.")
        }

        let respData = Data(buffer[0..<n])
        if let decoded = try? JSONDecoder().decode(HelperResponse.self, from: respData) {
            return decoded
        }
        return HelperResponse(ok: false, error: "Invalid response from system helper.")
    }

    func isHelperReady() -> Bool {
        let resp = sendRequest(HelperRequest(action: "ping"))
        return resp.ok
    }

    func installHelperViaGUI() -> (ok: Bool, error: String?) {
        let bundledHelper = Bundle.main.bundlePath + "/Contents/MacOS/focusshield-helper"
        guard FileManager.default.isExecutableFile(atPath: bundledHelper) else {
            return (false, "Bundled helper binary missing at \(bundledHelper).")
        }

        let plistContent = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key>
            <string>\(HelperIPC.daemonLabel)</string>
            <key>ProgramArguments</key>
            <array>
                <string>\(HelperIPC.daemonBinaryPath)</string>
            </array>
            <key>RunAtLoad</key>
            <true/>
            <key>KeepAlive</key>
            <true/>
        </dict>
        </plist>
        """

        let tempPlist = NSTemporaryDirectory() + "com.focusshield.helper.plist"
        do {
            try plistContent.write(toFile: tempPlist, atomically: true, encoding: .utf8)
        } catch {
            return (false, "Could not stage LaunchDaemon plist: \(error.localizedDescription)")
        }

        let escSrc = shellQuote(bundledHelper)
        let escDst = shellQuote(HelperIPC.daemonBinaryPath)
        let escTempPlist = shellQuote(tempPlist)
        let escDstPlist = shellQuote(HelperIPC.daemonPlistPath)
        let escDir = shellQuote("/Library/Application Support/FocusShield")

        let shellCmd = [
            "mkdir -p \(escDir)",
            "cp -f \(escSrc) \(escDst)",
            "chown root:wheel \(escDst)",
            "chmod 755 \(escDst)",
            "cp -f \(escTempPlist) \(escDstPlist)",
            "chown root:wheel \(escDstPlist)",
            "chmod 644 \(escDstPlist)",
            "launchctl bootout system/\(HelperIPC.daemonLabel) >/dev/null 2>&1 || true",
            "launchctl bootstrap system \(escDstPlist)",
            "sleep 0.4"
        ].joined(separator: " && ")

        let appleScriptSource = "do shell script \"\(escapeForAppleScript(shellCmd))\" with administrator privileges"
        var errorDict: NSDictionary?
        guard let script = NSAppleScript(source: appleScriptSource) else {
            return (false, "Could not create AppleScript authorization request.")
        }
        _ = script.executeAndReturnError(&errorDict)
        try? FileManager.default.removeItem(atPath: tempPlist)

        if let errorDict {
            let msg = (errorDict[NSAppleScript.errorMessage] as? String) ?? "Authorization cancelled or failed."
            return (false, msg)
        }

        if isHelperReady() {
            return (true, nil)
        }
        return (false, "Service installed, waiting for socket. Try toggling Focus Mode in a moment.")
    }

    private func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private func escapeForAppleScript(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}
