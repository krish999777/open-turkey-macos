import AppKit
import Foundation

final class AppBlocker {
    private var launchObserver: NSObjectProtocol?
    private var activateObserver: NSObjectProtocol?
    private var sweepTimer: Timer?
    private var active = false
    private var blockedApps: [BlockedApp] = []
    private var lastPopupByApp: [String: TimeInterval] = [:]

    var onBlockedAppAttempt: ((String) -> Void)?

    func startObserving() {
        let nc = NSWorkspace.shared.notificationCenter
        launchObserver = nc.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                return
            }
            self?.checkAndBlock(app: app)
        }

        activateObserver = nc.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                return
            }
            self?.checkAndBlock(app: app)
        }

        sweepTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.sweepRunningApps()
        }
    }

    func stopObserving() {
        let nc = NSWorkspace.shared.notificationCenter
        if let launchObserver { nc.removeObserver(launchObserver) }
        if let activateObserver { nc.removeObserver(activateObserver) }
        launchObserver = nil
        activateObserver = nil
        sweepTimer?.invalidate()
        sweepTimer = nil
    }

    func updateRules(active: Bool, blockedApps: [BlockedApp]) {
        self.active = active
        self.blockedApps = blockedApps
        if active {
            sweepRunningApps()
        }
    }

    func sweepRunningApps() {
        guard active, !blockedApps.isEmpty else { return }
        for app in NSWorkspace.shared.runningApplications {
            checkAndBlock(app: app)
        }
    }

    private func checkAndBlock(app: NSRunningApplication) {
        guard active else { return }
        if app.processIdentifier == ProcessInfo.processInfo.processIdentifier {
            return
        }
        guard let matched = matchBlockedApp(app) else { return }

        let terminated = app.terminate()
        if !terminated {
            _ = app.forceTerminate()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                if !app.isTerminated {
                    _ = app.forceTerminate()
                }
            }
        }

        let now = Date().timeIntervalSince1970
        let last = lastPopupByApp[matched.id] ?? 0
        if (now - last) > 2.0 {
            lastPopupByApp[matched.id] = now
            onBlockedAppAttempt?(matched.name)
        }
    }

    private func matchBlockedApp(_ running: NSRunningApplication) -> BlockedApp? {
        let bundleId = running.bundleIdentifier?.lowercased() ?? ""
        let localizedName = running.localizedName?.lowercased() ?? ""
        let bundlePath = running.bundleURL?.path.lowercased() ?? ""

        for blocked in blockedApps {
            if !bundleId.isEmpty && bundleId == blocked.id.lowercased() {
                return blocked
            }
            if let path = blocked.path?.lowercased(), !path.isEmpty, bundlePath == path {
                return blocked
            }
            if !localizedName.isEmpty && localizedName == blocked.name.lowercased() {
                return blocked
            }
        }
        return nil
    }
}
