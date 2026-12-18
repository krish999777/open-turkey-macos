import AppKit
import Foundation
import ServiceManagement

@MainActor
final class FocusManager: ObservableObject {
    @Published var config: AppConfig
    @Published var lockStatus: LockStatus
    @Published var helperReady: Bool = false
    @Published var launchAtLogin: Bool = false
    @Published var statusBanner: (text: String, isError: Bool)?
    @Published var installedAppSuggestions: [BlockedApp] = []

    let appBlocker = AppBlocker()
    let proxyServer = ProxyServer()
    let helperManager = HelperManager()
    let popupPresenter = BlockedPopupPresenter()

    private var tickTimer: Timer?
    private let configURL: URL

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("FocusShield", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.configURL = dir.appendingPathComponent("state.json")

        let loaded = Self.loadConfig(from: configURL)
        self.config = loaded
        self.lockStatus = LockStatus.compute(from: loaded.focusMode)
        self.helperReady = helperManager.isHelperReady()
        self.launchAtLogin = (SMAppService.mainApp.status == .enabled)
        self.installedAppSuggestions = Self.scanInstalledApps()

        wireSubsystems()
        syncAllBlockers(clearKey: nil)
        startTicker()
    }

    var hasMasterKey: Bool {
        config.masterKeyHash != nil && config.masterKeySalt != nil
    }

    private static func loadConfig(from url: URL) -> AppConfig {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(AppConfig.self, from: data) else {
            return .default
        }
        return decoded
    }

    private func saveConfig() {
        if let data = try? JSONEncoder().encode(config) {
            try? data.write(to: configURL, options: .atomic)
        }
    }

    private func wireSubsystems() {
        appBlocker.onBlockedAppAttempt = { [weak self] appName in
            guard let self else { return }
            self.popupPresenter.showBlockedPopup(targetName: appName, focusManager: self)
        }
        appBlocker.startObserving()

        proxyServer.onBlockedDomainAccessed = { [weak self] domain in
            guard let self else { return }
            self.popupPresenter.showBlockedPopup(targetName: domain, focusManager: self)
        }
        proxyServer.start(port: HelperIPC.pacPort)
    }

    private func startTicker() {
        tickTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshTick()
            }
        }
    }

    private func refreshTick() {
        let updated = LockStatus.compute(from: config.focusMode)
        if updated != lockStatus {
            lockStatus = updated
        }
    }

    private func syncAllBlockers(clearKey: String?) {
        let isActive = config.focusMode.active
        appBlocker.updateRules(active: isActive, blockedApps: config.blockedApps)
        proxyServer.updateRules(active: isActive, blockedSites: config.blockedSites)

        helperReady = helperManager.isHelperReady()
        guard helperReady else { return }

        if isActive {
            _ = helperManager.sendRequest(HelperRequest(
                action: "apply_block",
                domains: config.blockedSites,
                pacPort: Int(HelperIPC.pacPort),
                mode: config.focusMode.mode,
                endTime: config.focusMode.endTime,
                masterKey: nil,
                masterKeyHash: config.masterKeyHash,
                masterKeySalt: config.masterKeySalt
            ))
        } else {
            _ = helperManager.sendRequest(HelperRequest(
                action: "clear_block",
                domains: nil,
                pacPort: nil,
                mode: nil,
                endTime: nil,
                masterKey: clearKey,
                masterKeyHash: nil,
                masterKeySalt: nil
            ))
        }
    }

    // MARK: - Master Key Setup & Change

    func setupMasterKey(key: String, confirm: String) -> (ok: Bool, error: String?) {
        guard !hasMasterKey else {
            return (false, "Master Key is already configured.")
        }
        guard key.count >= 4 else {
            return (false, "Master Key must be at least 4 characters.")
        }
        guard key == confirm else {
            return (false, "Master Keys do not match.")
        }
        let salt = CryptoHelper.generateSalt()
        let hash = CryptoHelper.hashMasterKey(key, salt: salt)
        config.masterKeySalt = salt
        config.masterKeyHash = hash
        saveConfig()
        return (true, nil)
    }

    func changeMasterKey(current: String, next: String, confirm: String) -> (ok: Bool, error: String?) {
        guard CryptoHelper.verifyMasterKey(current, hash: config.masterKeyHash, salt: config.masterKeySalt) else {
            return (false, "Current Master Key is incorrect.")
        }
        guard next.count >= 4 else {
            return (false, "New Master Key must be at least 4 characters.")
        }
        guard next == confirm else {
            return (false, "New Master Keys do not match.")
        }
        let salt = CryptoHelper.generateSalt()
        let hash = CryptoHelper.hashMasterKey(next, salt: salt)
        config.masterKeySalt = salt
        config.masterKeyHash = hash
        saveConfig()
        if config.focusMode.active {
            syncAllBlockers(clearKey: nil)
        }
        statusBanner = ("Master Key updated.", false)
        return (true, nil)
    }

    func verifyMasterKey(_ input: String) -> Bool {
        CryptoHelper.verifyMasterKey(input, hash: config.masterKeyHash, salt: config.masterKeySalt)
    }

    // MARK: - Focus Mode Toggle

    func turnOn(mode: String, durationMinutes: Int?) -> (ok: Bool, error: String?) {
        guard hasMasterKey else {
            return (false, "Set your Master Key first.")
        }
        let now = Date().timeIntervalSince1970
        if mode == "timed" {
            let mins = durationMinutes ?? 30
            guard mins >= 1 && mins <= 1440 else {
                return (false, "Choose a duration between 1 and 1440 minutes.")
            }
            config.focusMode = FocusSessionState(
                active: true,
                mode: "timed",
                startedAt: now,
                durationMinutes: mins,
                endTime: now + Double(mins * 60)
            )
        } else {
            config.focusMode = FocusSessionState(
                active: true,
                mode: "until_off",
                startedAt: now,
                durationMinutes: nil,
                endTime: nil
            )
        }

        saveConfig()
        lockStatus = LockStatus.compute(from: config.focusMode)
        syncAllBlockers(clearKey: nil)

        if !helperReady && !config.blockedSites.isEmpty {
            statusBanner = ("Focus Mode ON for apps. Click 'Enable Website Blocking' above to also block sites across Chrome profiles.", false)
        } else {
            statusBanner = nil
        }
        return (true, nil)
    }

    func turnOffNormal() -> (ok: Bool, error: String?) {
        let current = LockStatus.compute(from: config.focusMode)
        if current.locked {
            return (false, "Timer is still locked. Use your Master Key to turn off early.")
        }
        config.focusMode = .inactive
        saveConfig()
        lockStatus = LockStatus.compute(from: config.focusMode)
        syncAllBlockers(clearKey: nil)
        popupPresenter.close()
        statusBanner = nil
        return (true, nil)
    }

    func turnOffWithMasterKey(_ masterKey: String) -> (ok: Bool, error: String?) {
        guard verifyMasterKey(masterKey) else {
            return (false, "Incorrect Master Key.")
        }
        config.focusMode = .inactive
        saveConfig()
        lockStatus = LockStatus.compute(from: config.focusMode)
        syncAllBlockers(clearKey: masterKey)
        popupPresenter.close()
        statusBanner = ("Focus Mode turned off with Master Key.", false)
        return (true, nil)
    }

    // MARK: - Master Key Gated Settings (Apps & Websites)

    func addSite(_ rawDomain: String, masterKey: String) -> (ok: Bool, error: String?) {
        guard verifyMasterKey(masterKey) else {
            return (false, "Incorrect Master Key.")
        }
        guard let normalized = DomainAndAppDefaults.normalizeDomain(rawDomain) else {
            return (false, "Enter a valid domain such as youtube.com or x.com.")
        }
        if config.blockedSites.contains(normalized) {
            return (false, "\(normalized) is already in your blocked websites.")
        }
        config.blockedSites.append(normalized)
        saveConfig()
        syncAllBlockers(clearKey: nil)
        statusBanner = ("\(normalized) added to blocked websites.", false)
        return (true, nil)
    }

    func removeSite(_ domain: String, masterKey: String) -> (ok: Bool, error: String?) {
        guard verifyMasterKey(masterKey) else {
            return (false, "Incorrect Master Key.")
        }
        config.blockedSites.removeAll { $0 == domain }
        saveConfig()
        syncAllBlockers(clearKey: nil)
        statusBanner = ("\(domain) removed from blocked websites.", false)
        return (true, nil)
    }

    func addApp(_ app: BlockedApp, masterKey: String) -> (ok: Bool, error: String?) {
        guard verifyMasterKey(masterKey) else {
            return (false, "Incorrect Master Key.")
        }
        if app.id.lowercased() == (Bundle.main.bundleIdentifier?.lowercased() ?? "com.focusshield.app") {
            return (false, "Cannot block FocusShield itself.")
        }
        if config.blockedApps.contains(where: { $0.id.lowercased() == app.id.lowercased() }) {
            return (false, "\(app.name) is already in your blocked apps.")
        }
        config.blockedApps.append(app)
        saveConfig()
        syncAllBlockers(clearKey: nil)
        statusBanner = ("\(app.name) added to blocked apps.", false)
        return (true, nil)
    }

    func removeApp(_ app: BlockedApp, masterKey: String) -> (ok: Bool, error: String?) {
        guard verifyMasterKey(masterKey) else {
            return (false, "Incorrect Master Key.")
        }
        config.blockedApps.removeAll { $0.id == app.id }
        saveConfig()
        syncAllBlockers(clearKey: nil)
        statusBanner = ("\(app.name) removed from blocked apps.", false)
        return (true, nil)
    }

    // MARK: - System Website Blocker Setup & Launch at Login

    func installSystemWebsiteBlocker() {
        let result = helperManager.installHelperViaGUI()
        helperReady = helperManager.isHelperReady()
        if result.ok {
            if config.focusMode.active {
                syncAllBlockers(clearKey: nil)
            }
            statusBanner = ("System Website Blocker enabled for all Chrome profiles and browsers.", false)
        } else {
            statusBanner = (result.error ?? "Failed to enable system website blocker.", true)
        }
    }

    func toggleLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
        } catch {
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
            statusBanner = ("Could not update Launch at Login: \(error.localizedDescription)", true)
        }
    }

    static func parseAppBundle(at url: URL) -> BlockedApp? {
        guard let bundle = Bundle(url: url),
              let bundleId = bundle.bundleIdentifier else {
            return nil
        }
        let displayName =
            (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String) ??
            (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String) ??
            url.deletingPathExtension().lastPathComponent
        return BlockedApp(id: bundleId, name: displayName, path: url.path)
    }

    static func scanInstalledApps() -> [BlockedApp] {
        let preferredNames = ["WhatsApp", "Discord", "Messages", "Slack", "Spotify", "Steam", "Telegram"]
        var found: [BlockedApp] = []
        let fm = FileManager.default
        let roots = ["/Applications", "/System/Applications"]

        for root in roots {
            guard let items = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for item in items where item.hasSuffix(".app") {
                let nameNoExt = String(item.dropLast(4))
                if preferredNames.contains(where: { $0.caseInsensitiveCompare(nameNoExt) == .orderedSame }) {
                    let url = URL(fileURLWithPath: root).appendingPathComponent(item)
                    if let parsed = parseAppBundle(at: url),
                       !found.contains(where: { $0.id == parsed.id }) {
                        found.append(parsed)
                    }
                }
            }
        }
        return found.sorted { $0.name < $1.name }
    }
}
