import Foundation
import CryptoKit

struct BlockedApp: Codable, Identifiable, Equatable, Hashable {
    var id: String // Bundle identifier, e.g. "net.whatsapp.WhatsApp"
    var name: String
    var path: String?
}

struct FocusSessionState: Codable, Equatable {
    var active: Bool
    var mode: String // "timed" | "until_off"
    var startedAt: TimeInterval?
    var durationMinutes: Int?
    var endTime: TimeInterval?

    static let inactive = FocusSessionState(
        active: false,
        mode: "until_off",
        startedAt: nil,
        durationMinutes: nil,
        endTime: nil
    )
}

struct LockStatus: Equatable {
    let active: Bool
    let locked: Bool
    let expiredPendingOff: Bool
    let remainingSeconds: Int
    let mode: String
    let endTime: TimeInterval?

    static func compute(from session: FocusSessionState, now: TimeInterval = Date().timeIntervalSince1970) -> LockStatus {
        guard session.active else {
            return LockStatus(
                active: false,
                locked: false,
                expiredPendingOff: false,
                remainingSeconds: 0,
                mode: session.mode,
                endTime: nil
            )
        }

        if session.mode == "timed", let end = session.endTime {
            let remaining = max(0, Int(ceil(end - now)))
            if remaining > 0 {
                return LockStatus(
                    active: true,
                    locked: true,
                    expiredPendingOff: false,
                    remainingSeconds: remaining,
                    mode: "timed",
                    endTime: end
                )
            }
            // Timer expired: stays ON until user manually turns it off!
            return LockStatus(
                active: true,
                locked: false,
                expiredPendingOff: true,
                remainingSeconds: 0,
                mode: "timed",
                endTime: end
            )
        }

        return LockStatus(
            active: true,
            locked: false,
            expiredPendingOff: false,
            remainingSeconds: 0,
            mode: "until_off",
            endTime: nil
        )
    }

    var clockString: String {
        let hrs = remainingSeconds / 3600
        let mins = (remainingSeconds % 3600) / 60
        let secs = remainingSeconds % 60
        if hrs > 0 {
            return String(format: "%02d:%02d:%02d", hrs, mins, secs)
        }
        return String(format: "%02d:%02d", mins, secs)
    }

    var endTimeFormatted: String? {
        guard let endTime else { return nil }
        let df = DateFormatter()
        df.timeStyle = .short
        df.dateStyle = .none
        return df.string(from: Date(timeIntervalSince1970: endTime))
    }
}

struct AppConfig: Codable {
    var masterKeyHash: String?
    var masterKeySalt: String?
    var blockedApps: [BlockedApp]
    var blockedSites: [String]
    var focusMode: FocusSessionState

    static let `default` = AppConfig(
        masterKeyHash: nil,
        masterKeySalt: nil,
        blockedApps: DomainAndAppDefaults.defaultBlockedApps,
        blockedSites: DomainAndAppDefaults.defaultBlockedSites,
        focusMode: .inactive
    )
}

enum DomainAndAppDefaults {
    static let defaultBlockedApps: [BlockedApp] = [
        BlockedApp(
            id: "net.whatsapp.WhatsApp",
            name: "WhatsApp",
            path: "/Applications/WhatsApp.app"
        )
    ]

    static let defaultBlockedSites: [String] = [
        "x.com",
        "twitter.com",
        "reddit.com",
        "linkedin.com",
        "web.whatsapp.com"
    ]

    static func normalizeDomain(_ raw: String) -> String? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.isEmpty { return nil }
        if let schemeRange = value.range(of: "://") {
            value = String(value[schemeRange.upperBound...])
        }
        if let slash = value.firstIndex(of: "/") {
            value = String(value[..<slash])
        }
        if let q = value.firstIndex(of: "?") {
            value = String(value[..<q])
        }
        if let hash = value.firstIndex(of: "#") {
            value = String(value[..<hash])
        }
        if let colon = value.firstIndex(of: ":") {
            value = String(value[..<colon])
        }
        if value.hasPrefix("www.") {
            value = String(value.dropFirst(4))
        }
        value = value.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let pattern = #"^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)+$"#
        guard value.range(of: pattern, options: .regularExpression) != nil else {
            return nil
        }
        return value
    }

    static func matchesBlockedDomain(_ host: String, blockedSites: [String]) -> String? {
        var clean = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let colon = clean.firstIndex(of: ":") {
            clean = String(clean[..<colon])
        }
        if clean.hasPrefix("www.") {
            clean = String(clean.dropFirst(4))
        }
        for site in blockedSites {
            if clean == site || clean.hasSuffix(".\(site)") {
                return site
            }
        }
        return nil
    }
}

enum CryptoHelper {
    static func generateSalt(length: Int = 16) -> String {
        var bytes = [UInt8](repeating: 0, count: length)
        _ = SecRandomCopyBytes(kSecRandomDefault, length, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    static func hashMasterKey(_ key: String, salt: String) -> String {
        let data = Data("\(salt):\(key)".utf8)
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func verifyMasterKey(_ input: String, hash: String?, salt: String?) -> Bool {
        guard !input.isEmpty, let hash, let salt else { return false }
        let computed = hashMasterKey(input, salt: salt)
        guard computed.count == hash.count else { return false }
        var diff: UInt8 = 0
        for (a, b) in zip(computed.utf8, hash.utf8) {
            diff |= (a ^ b)
        }
        return diff == 0
    }
}

enum HelperIPC {
    static let socketPath = "/var/run/focusshield.sock"
    static let pacPort: UInt16 = 17389
    static let daemonLabel = "com.focusshield.helper"
    static let daemonBinaryPath = "/Library/Application Support/FocusShield/focusshield-helper"
    static let daemonPlistPath = "/Library/LaunchDaemons/com.focusshield.helper.plist"
    static let daemonStatePath = "/Library/Application Support/FocusShield/daemon-state.json"
}

struct HelperRequest: Codable {
    var action: String // "ping" | "apply_block" | "clear_block"
    var domains: [String]?
    var pacPort: Int?
    var mode: String?
    var endTime: TimeInterval?
    var masterKey: String?
    var masterKeyHash: String?
    var masterKeySalt: String?
}

struct HelperResponse: Codable {
    var ok: Bool
    var error: String?
    var version: String?
}
