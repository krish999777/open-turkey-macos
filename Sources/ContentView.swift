import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum PendingProtectedAction {
    case turnOffEarly
    case addSite(String)
    case removeSite(String)
    case addApp(BlockedApp)
    case removeApp(BlockedApp)

    var title: String {
        switch self {
        case .turnOffEarly: return "Turn Off Focus Mode Early"
        case .addSite(let d): return "Add Website (\(d))"
        case .removeSite(let d): return "Remove Website (\(d))"
        case .addApp(let a): return "Add App (\(a.name))"
        case .removeApp(let a): return "Remove App (\(a.name))"
        }
    }

    var description: String {
        switch self {
        case .turnOffEarly:
            return "The timer is still locked. Enter your Master Key to turn Focus Mode off now."
        case .addSite(let d):
            return "Enter your Master Key to add \(d) across all Chrome profiles and browsers."
        case .removeSite(let d):
            return "Enter your Master Key to remove \(d) from blocked websites."
        case .addApp(let a):
            return "Enter your Master Key to block \(a.name) while Focus Mode is active."
        case .removeApp(let a):
            return "Enter your Master Key to remove \(a.name) from blocked apps."
        }
    }

    var isDestructive: Bool {
        switch self {
        case .turnOffEarly, .removeSite, .removeApp: return true
        default: return false
        }
    }
}

struct ContentView: View {
    @ObservedObject var focusManager: FocusManager

    // Setup state
    @State private var setupKey = ""
    @State private var setupConfirm = ""
    @State private var setupError: String?

    // Duration selection
    @State private var selectedPreset: String = "30" // "15", "30", "60", "120", "until_off", "custom"
    @State private var customMinutesText: String = "45"

    // Add website field
    @State private var newSiteInput = ""
    @State private var siteInputError: String?

    // Inline Master Key Gate
    @State private var pendingAction: PendingProtectedAction?
    @State private var gateKeyInput = ""
    @State private var gateError: String?

    // Change Master Key sheet/drawer
    @State private var showChangeKey = false
    @State private var currentKey = ""
    @State private var nextKey = ""
    @State private var confirmNextKey = ""
    @State private var changeKeyError: String?

    private let indigo = Color(red: 0.11, green: 0.16, blue: 0.29)
    private let paper = Color(red: 0.97, green: 0.96, blue: 0.93)
    private let cardBg = Color(red: 0.94, green: 0.92, blue: 0.89)
    private let hairline = Color(red: 0.81, green: 0.79, blue: 0.73)
    private let cinnabar = Color(red: 0.78, green: 0.24, blue: 0.17)
    private let sage = Color(red: 0.18, green: 0.44, blue: 0.34)
    private let inkText = Color(red: 0.11, green: 0.13, blue: 0.12)
    private let secondaryText = Color(red: 0.31, green: 0.33, blue: 0.32)

    var body: some View {
        VStack(spacing: 0) {
            headerBar

            ScrollView {
                if !focusManager.hasMasterKey {
                    setupView
                        .padding(18)
                } else {
                    mainView
                        .padding(18)
                }
            }
            .background(paper)
        }
        .frame(minWidth: 480, idealWidth: 510, minHeight: 620, idealHeight: 690)
    }

    private var headerBar: some View {
        let lock = focusManager.lockStatus
        return HStack {
            HStack(spacing: 10) {
                Image(systemName: "shield.lefthalf.filled")
                    .font(.system(size: 18, weight: .semibold))
                Text("FocusShield")
                    .font(.system(size: 17, weight: .bold))
            }
            .foregroundColor(.white)

            Spacer()

            Text(headerBadgeText(lock))
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundColor(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(headerBadgeColor(lock))
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(indigo)
    }

    private func headerBadgeText(_ lock: LockStatus) -> String {
        if !focusManager.hasMasterKey { return "SETUP" }
        if !lock.active { return "OFF" }
        if lock.locked { return "LOCKED · \(lock.clockString)" }
        if lock.expiredPendingOff { return "DONE · ON" }
        return "ON · UNTIL OFF"
    }

    private func headerBadgeColor(_ lock: LockStatus) -> Color {
        if !focusManager.hasMasterKey || !lock.active {
            return Color.white.opacity(0.16)
        }
        return lock.expiredPendingOff ? sage : cinnabar
    }

    // MARK: - First-run Setup View

    private var setupView: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Set Your Master Key")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(indigo)

                Text("You will need your Master Key to add or remove blocked apps/websites, change settings, or turn off Focus Mode before a timer finishes.")
                    .font(.system(size: 13))
                    .foregroundColor(secondaryText)

                VStack(alignment: .leading, spacing: 6) {
                    Text("Master Key")
                        .font(.system(size: 12, weight: .semibold))
                    SecureField("Minimum 4 characters", text: $setupKey)
                        .textFieldStyle(.roundedBorder)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Confirm Master Key")
                        .font(.system(size: 12, weight: .semibold))
                    SecureField("Re-enter Master Key", text: $setupConfirm)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(submitSetup)
                }

                if let setupError {
                    Text(setupError)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Color(red: 0.62, green: 0.17, blue: 0.11))
                }

                Button(action: submitSetup) {
                    Text("Save Master Key & Continue")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(indigo)
                        .foregroundColor(.white)
                }
                .buttonStyle(.plain)
            }
            .padding(16)
            .background(cardBg)
            .overlay(Rectangle().stroke(hairline, lineWidth: 1))

            VStack(alignment: .leading, spacing: 8) {
                Text("PRE-CONFIGURED DEFAULTS")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(indigo)

                Text("WhatsApp desktop app + x.com, twitter.com, reddit.com, linkedin.com, and web.whatsapp.com. Editable anytime with your Master Key.")
                    .font(.system(size: 12))
                    .foregroundColor(secondaryText)
            }
        }
    }

    private func submitSetup() {
        let res = focusManager.setupMasterKey(key: setupKey, confirm: setupConfirm)
        if res.ok {
            setupKey = ""
            setupConfirm = ""
            setupError = nil
        } else {
            setupError = res.error
        }
    }

    // MARK: - Main Control View

    private var mainView: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let banner = focusManager.statusBanner {
                HStack {
                    Text(banner.text)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(banner.isError ? Color(red: 0.56, green: 0.15, blue: 0.09) : Color(red: 0.11, green: 0.29, blue: 0.22))
                    Spacer()
                    Button {
                        focusManager.statusBanner = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                    }
                    .buttonStyle(.plain)
                }
                .padding(10)
                .background(banner.isError ? Color(red: 0.99, green: 0.92, blue: 0.91) : Color(red: 0.89, green: 0.94, blue: 0.91))
                .overlay(Rectangle().stroke(banner.isError ? cinnabar : sage, lineWidth: 1))
            }

            // System Website Blocker status / 1-click setup
            systemBlockerCard

            // Session Control Card
            sessionControlCard

            // Inline Master Key Verification Panel
            if let pendingAction {
                keyGateCard(pendingAction)
            }

            // Blocked Apps (WhatsApp etc.)
            blockedAppsSection

            // Blocked Websites (All Chrome Profiles + Browsers)
            blockedSitesSection

            // Change Master Key Drawer
            if showChangeKey {
                changeKeyCard
            }

            // Footer
            footerBar
        }
    }

    private var systemBlockerCard: some View {
        HStack(spacing: 12) {
            Image(systemName: focusManager.helperReady ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                .font(.system(size: 18))
                .foregroundColor(focusManager.helperReady ? sage : cinnabar)

            VStack(alignment: .leading, spacing: 2) {
                Text(focusManager.helperReady ? "System Website Blocker Active" : "Website Blocker Needs 1-Time Setup")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(inkText)
                Text(focusManager.helperReady
                     ? "Blocks listed websites across all Chrome profiles and browsers without an extension."
                     : "App blocking works now. Click Enable to also block websites across all Chrome profiles.")
                    .font(.system(size: 11.5))
                    .foregroundColor(secondaryText)
            }

            Spacer()

            if !focusManager.helperReady {
                Button {
                    focusManager.installSystemWebsiteBlocker()
                } label: {
                    Text("Enable")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(indigo)
                        .foregroundColor(.white)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .background(Color.white)
        .overlay(Rectangle().stroke(focusManager.helperReady ? sage.opacity(0.6) : cinnabar.opacity(0.7), lineWidth: 1))
    }

    private var sessionControlCard: some View {
        let lock = focusManager.lockStatus
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(sessionHeadline(lock))
                        .font(.system(size: 26, weight: .semibold, design: .monospaced))
                        .foregroundColor(lock.active ? (lock.expiredPendingOff ? sage : cinnabar) : indigo)

                    Text(sessionSubtitle(lock))
                        .font(.system(size: 12))
                        .foregroundColor(secondaryText)
                }

                Spacer()

                Button(action: handleFocusToggle) {
                    HStack(spacing: 8) {
                        Image(systemName: lock.locked ? "lock.fill" : (lock.active ? "power" : "play.fill"))
                            .font(.system(size: 12, weight: .bold))
                        Text(lock.locked ? "LOCKED" : (lock.active ? "TURN OFF" : "TURN ON"))
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(lock.active ? (lock.expiredPendingOff ? sage : cinnabar) : indigo)
                    .foregroundColor(.white)
                }
                .buttonStyle(.plain)
            }

            if !lock.active {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 0) {
                        durationButton("15m", key: "15")
                        durationButton("30m", key: "30")
                        durationButton("1h", key: "60")
                        durationButton("2h", key: "120")
                        durationButton("Until Off", key: "until_off")
                        durationButton("Custom", key: "custom")
                    }
                    .overlay(Rectangle().stroke(hairline, lineWidth: 1))

                    if selectedPreset == "custom" {
                        HStack(spacing: 8) {
                            Text("Duration:")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(inkText)
                            TextField("Minutes", text: $customMinutesText)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 80)
                            Text("minutes (1–1440)")
                                .font(.system(size: 12))
                                .foregroundColor(secondaryText)
                        }
                    }
                }
            }

            if lock.locked {
                Divider()
                HStack {
                    Text("Locked until timer ends. Need an early exit?")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Color(red: 0.62, green: 0.17, blue: 0.11))
                    Spacer()
                    Button {
                        openKeyGate(.turnOffEarly)
                    } label: {
                        Text("Master Key Off")
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(cinnabar)
                            .foregroundColor(.white)
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider()

            Text(lockRuleNote(lock))
                .font(.system(size: 12))
                .foregroundColor(secondaryText)
        }
        .padding(14)
        .background(cardBg)
        .overlay(Rectangle().stroke(hairline, lineWidth: 1))
    }

    private func durationButton(_ title: String, key: String) -> some View {
        let isSelected = selectedPreset == key
        return Button {
            selectedPreset = key
        } label: {
            Text(title)
                .font(.system(size: 11.5, weight: isSelected ? .bold : .medium, design: .monospaced))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .background(isSelected ? indigo : paper)
                .foregroundColor(isSelected ? .white : inkText)
        }
        .buttonStyle(.plain)
    }

    private func sessionHeadline(_ lock: LockStatus) -> String {
        if !lock.active { return "Off" }
        if lock.locked { return lock.clockString }
        if lock.expiredPendingOff { return "00:00" }
        return "Until Off"
    }

    private func sessionSubtitle(_ lock: LockStatus) -> String {
        if !lock.active { return "Pick a duration and turn Focus Mode on." }
        if lock.locked { return "Locked until \(lock.endTimeFormatted ?? "timer ends")" }
        if lock.expiredPendingOff { return "Timer complete — still blocking apps & sites" }
        return "Blocking selected apps & websites"
    }

    private func lockRuleNote(_ lock: LockStatus) -> String {
        if !lock.active {
            if selectedPreset == "until_off" {
                return "Focus Mode stays active until you turn it back off."
            }
            return "Timed sessions lock normal turn-off until complete, then stay ON until you manually turn them off."
        }
        if lock.locked {
            return "Cannot turn off normally before timer finishes. Even after expiry, Focus Mode stays on until turned off."
        }
        if lock.expiredPendingOff {
            return "Timer finished. Click TURN OFF above whenever you are ready to end Focus Mode."
        }
        return "Focus Mode stays on until you turn it off."
    }

    private func handleFocusToggle() {
        let lock = focusManager.lockStatus
        if !lock.active {
            if selectedPreset == "until_off" {
                _ = focusManager.turnOn(mode: "until_off", durationMinutes: nil)
            } else {
                let mins = selectedPreset == "custom" ? Int(customMinutesText.trimmingCharacters(in: .whitespaces)) : Int(selectedPreset)
                let res = focusManager.turnOn(mode: "timed", durationMinutes: mins)
                if !res.ok {
                    focusManager.statusBanner = (res.error ?? "Invalid duration.", true)
                }
            }
        } else if lock.locked {
            openKeyGate(.turnOffEarly)
        } else {
            _ = focusManager.turnOffNormal()
        }
    }

    // MARK: - Master Key Gate

    private func openKeyGate(_ action: PendingProtectedAction) {
        showChangeKey = false
        pendingAction = action
        gateKeyInput = ""
        gateError = nil
    }

    private func keyGateCard(_ action: PendingProtectedAction) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 12))
                    Text(action.title)
                        .font(.system(size: 13, weight: .bold))
                }
                .foregroundColor(indigo)

                Spacer()

                Button {
                    pendingAction = nil
                    gateKeyInput = ""
                    gateError = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(secondaryText)
                }
                .buttonStyle(.plain)
            }

            Text(action.description)
                .font(.system(size: 12))
                .foregroundColor(secondaryText)

            HStack(spacing: 8) {
                SecureField("Enter Master Key", text: $gateKeyInput)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(submitKeyGate)

                Button(action: submitKeyGate) {
                    Text(action.isDestructive ? "Confirm" : "Verify & Save")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(action.isDestructive ? cinnabar : indigo)
                        .foregroundColor(.white)
                }
                .buttonStyle(.plain)
            }

            if let gateError {
                Text(gateError)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Color(red: 0.62, green: 0.17, blue: 0.11))
            }
        }
        .padding(12)
        .background(Color.white)
        .overlay(Rectangle().stroke(indigo, lineWidth: 1.5))
    }

    private func submitKeyGate() {
        guard let action = pendingAction else { return }
        let res: (ok: Bool, error: String?)
        switch action {
        case .turnOffEarly:
            res = focusManager.turnOffWithMasterKey(gateKeyInput)
        case .addSite(let domain):
            res = focusManager.addSite(domain, masterKey: gateKeyInput)
            if res.ok { newSiteInput = "" }
        case .removeSite(let domain):
            res = focusManager.removeSite(domain, masterKey: gateKeyInput)
        case .addApp(let app):
            res = focusManager.addApp(app, masterKey: gateKeyInput)
        case .removeApp(let app):
            res = focusManager.removeApp(app, masterKey: gateKeyInput)
        }

        if res.ok {
            pendingAction = nil
            gateKeyInput = ""
            gateError = nil
        } else {
            gateError = res.error ?? "Verification failed."
        }
    }

    // MARK: - Blocked Apps Section

    private var blockedAppsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("BLOCKED MAC APPS (\(focusManager.config.blockedApps.count))")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundColor(indigo)
                Spacer()
                Button(action: pickApplicationFromDisk) {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                        Text("Choose App...")
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(indigo)
                    .foregroundColor(.white)
                }
                .buttonStyle(.plain)
            }

            Divider()

            if focusManager.config.blockedApps.isEmpty {
                Text("No Mac apps blocked. Click 'Choose App...' to block WhatsApp or any application.")
                    .font(.system(size: 12))
                    .foregroundColor(secondaryText)
                    .padding(.vertical, 6)
            } else {
                VStack(spacing: 0) {
                    ForEach(focusManager.config.blockedApps) { app in
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(app.name)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(inkText)
                                Text(app.id)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(secondaryText)
                            }
                            Spacer()
                            Button {
                                openKeyGate(.removeApp(app))
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "lock.fill")
                                        .font(.system(size: 10))
                                    Text("Remove")
                                }
                                .font(.system(size: 11.5, weight: .semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(cardBg)
                                .foregroundColor(secondaryText)
                                .overlay(Rectangle().stroke(hairline, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.vertical, 7)
                        Divider()
                    }
                }
            }

            let unaddedSuggestions = focusManager.installedAppSuggestions.filter { suggestion in
                !focusManager.config.blockedApps.contains(where: { $0.id.lowercased() == suggestion.id.lowercased() })
            }
            if !unaddedSuggestions.isEmpty {
                HStack(spacing: 6) {
                    Text("Quick add:")
                        .font(.system(size: 11.5))
                        .foregroundColor(secondaryText)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(unaddedSuggestions) { suggestion in
                                Button {
                                    openKeyGate(.addApp(suggestion))
                                } label: {
                                    Text("+ \(suggestion.name)")
                                        .font(.system(size: 11.5, weight: .medium))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(Color.white)
                                        .foregroundColor(indigo)
                                        .overlay(Rectangle().stroke(hairline, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
    }

    private func pickApplicationFromDisk() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [UTType.applicationBundle]
        panel.prompt = "Select App to Block"

        if panel.runModal() == .OK, let url = panel.url {
            if let parsed = FocusManager.parseAppBundle(at: url) {
                openKeyGate(.addApp(parsed))
            } else {
                focusManager.statusBanner = ("Selected item is not a valid macOS application bundle.", true)
            }
        }
    }

    // MARK: - Blocked Websites Section

    private var blockedSitesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("BLOCKED WEBSITES (\(focusManager.config.blockedSites.count))")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundColor(indigo)
                Spacer()
                HStack(spacing: 4) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 10))
                    Text("Master Key to edit")
                }
                .font(.system(size: 11.5))
                .foregroundColor(secondaryText)
            }

            Divider()

            if focusManager.config.blockedSites.isEmpty {
                Text("No websites blocked yet.")
                    .font(.system(size: 12))
                    .foregroundColor(secondaryText)
                    .padding(.vertical, 6)
            } else {
                VStack(spacing: 0) {
                    ForEach(focusManager.config.blockedSites, id: \.self) { site in
                        HStack {
                            Text(site)
                                .font(.system(size: 13, weight: .medium, design: .monospaced))
                                .foregroundColor(inkText)
                            Spacer()
                            Button {
                                openKeyGate(.removeSite(site))
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "lock.fill")
                                        .font(.system(size: 10))
                                    Text("Remove")
                                }
                                .font(.system(size: 11.5, weight: .semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(cardBg)
                                .foregroundColor(secondaryText)
                                .overlay(Rectangle().stroke(hairline, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.vertical, 7)
                        Divider()
                    }
                }
            }

            HStack(spacing: 8) {
                TextField("Add domain (e.g. youtube.com)", text: $newSiteInput)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(triggerAddSite)

                Button(action: triggerAddSite) {
                    Text("Add Site")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(indigo)
                        .foregroundColor(.white)
                }
                .buttonStyle(.plain)
            }

            if let siteInputError {
                Text(siteInputError)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Color(red: 0.62, green: 0.17, blue: 0.11))
            }
        }
    }

    private func triggerAddSite() {
        siteInputError = nil
        guard let normalized = DomainAndAppDefaults.normalizeDomain(newSiteInput) else {
            siteInputError = "Enter a valid domain such as youtube.com or x.com."
            return
        }
        if focusManager.config.blockedSites.contains(normalized) {
            siteInputError = "\(normalized) is already blocked."
            return
        }
        openKeyGate(.addSite(normalized))
    }

    // MARK: - Change Master Key & Footer

    private var changeKeyCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Update Master Key")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(indigo)
                Spacer()
                Button {
                    showChangeKey = false
                    changeKeyError = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12))
                }
                .buttonStyle(.plain)
            }

            SecureField("Current Master Key", text: $currentKey)
                .textFieldStyle(.roundedBorder)
            SecureField("New Master Key (min 4 chars)", text: $nextKey)
                .textFieldStyle(.roundedBorder)
            SecureField("Confirm New Master Key", text: $confirmNextKey)
                .textFieldStyle(.roundedBorder)
                .onSubmit(submitChangeKey)

            if let changeKeyError {
                Text(changeKeyError)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Color(red: 0.62, green: 0.17, blue: 0.11))
            }

            Button(action: submitChangeKey) {
                Text("Update Master Key")
                    .font(.system(size: 12.5, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(indigo)
                    .foregroundColor(.white)
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .background(cardBg)
        .overlay(Rectangle().stroke(hairline, lineWidth: 1))
    }

    private func submitChangeKey() {
        let res = focusManager.changeMasterKey(current: currentKey, next: nextKey, confirm: confirmNextKey)
        if res.ok {
            currentKey = ""
            nextKey = ""
            confirmNextKey = ""
            changeKeyError = nil
            showChangeKey = false
        } else {
            changeKeyError = res.error
        }
    }

    private var footerBar: some View {
        VStack(spacing: 8) {
            Divider()
            HStack {
                Toggle("Launch at Login", isOn: Binding(
                    get: { focusManager.launchAtLogin },
                    set: { focusManager.toggleLaunchAtLogin($0) }
                ))
                .toggleStyle(.checkbox)
                .font(.system(size: 12))

                Spacer()

                Button {
                    pendingAction = nil
                    showChangeKey.toggle()
                    changeKeyError = nil
                } label: {
                    Text("Change Master Key")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(indigo)
                        .underline()
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, 4)
    }
}
