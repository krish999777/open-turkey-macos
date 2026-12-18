import AppKit
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem!
    private var mainWindow: NSWindow?
    private var focusManager: FocusManager!
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        setupMainMenu()
        focusManager = FocusManager()

        setupMenuBar()
        observeStatusBarTitle()
        showMainWindow()
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // App menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit FocusShield", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // Edit menu (enables Cmd+V Paste, Cmd+C Copy, Cmd+X Cut, Cmd+A Select All, Undo/Redo in TextField & SecureField)
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Delete", action: #selector(NSText.delete(_:)), keyEquivalent: "")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // Window menu
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainWindow()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Keep running in the menu bar so app/website blocking stays active!
        false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let lock = LockStatus.compute(from: focusManager.config.focusMode)
        guard lock.locked else {
            return .terminateNow
        }

        // Prevent accidental or impulsive quitting while timer-locked without Master Key
        let alert = NSAlert()
        alert.messageText = "Focus Mode is Timer-Locked"
        alert.informativeText = "Enter your Master Key to turn off Focus Mode and quit FocusShield."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Unlock & Quit")
        alert.addButton(withTitle: "Cancel")

        let input = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        input.placeholderString = "Master Key"
        alert.accessoryView = input
        NSApp.activate(ignoringOtherApps: true)

        if alert.runModal() == .alertFirstButtonReturn {
            let res = focusManager.turnOffWithMasterKey(input.stringValue)
            if res.ok {
                return .terminateNow
            }
            let errAlert = NSAlert()
            errAlert.messageText = "Incorrect Master Key"
            errAlert.informativeText = "Focus Mode remains locked."
            errAlert.runModal()
        }
        return .terminateCancel
    }

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        updateMenuBarDisplay(focusManager.lockStatus)
        rebuildMenu()
    }

    private func observeStatusBarTitle() {
        focusManager.$lockStatus
            .receive(on: RunLoop.main)
            .sink { [weak self] status in
                self?.updateMenuBarDisplay(status)
                self?.rebuildMenu()
            }
            .store(in: &cancellables)
    }

    private func updateMenuBarDisplay(_ status: LockStatus) {
        guard let button = statusItem.button else { return }
        if !status.active {
            button.image = NSImage(systemSymbolName: "shield", accessibilityDescription: "FocusShield")
            button.title = ""
        } else if status.locked {
            button.image = NSImage(systemSymbolName: "lock.shield.fill", accessibilityDescription: "FocusShield Locked")
            button.title = " \(status.clockString)"
        } else if status.expiredPendingOff {
            button.image = NSImage(systemSymbolName: "checkmark.shield.fill", accessibilityDescription: "FocusShield Timer Done")
            button.title = " Done"
        } else {
            button.image = NSImage(systemSymbolName: "shield.fill", accessibilityDescription: "FocusShield On")
            button.title = " On"
        }
    }

    private func rebuildMenu() {
        let menu = NSMenu()
        let lock = focusManager.lockStatus

        let stateText: String
        if !lock.active {
            stateText = "Focus Mode: Off"
        } else if lock.locked {
            stateText = "Focus Mode: Locked (\(lock.clockString))"
        } else if lock.expiredPendingOff {
            stateText = "Focus Mode: Timer Done (Still On)"
        } else {
            stateText = "Focus Mode: On (Until Off)"
        }

        let statusLine = NSMenuItem(title: stateText, action: nil, keyEquivalent: "")
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(.separator())

        let openItem = NSMenuItem(title: "Open FocusShield", action: #selector(openFromMenu), keyEquivalent: "o")
        openItem.target = self
        menu.addItem(openItem)

        if !lock.active && focusManager.hasMasterKey {
            let quick30 = NSMenuItem(title: "Start 30m Focus Session", action: #selector(quickStart30), keyEquivalent: "")
            quick30.target = self
            menu.addItem(quick30)

            let quickUntilOff = NSMenuItem(title: "Turn On Until Off", action: #selector(quickStartUntilOff), keyEquivalent: "")
            quickUntilOff.target = self
            menu.addItem(quickUntilOff)
        } else if lock.active && !lock.locked {
            let turnOff = NSMenuItem(title: "Turn Off Focus Mode", action: #selector(quickTurnOff), keyEquivalent: "")
            turnOff.target = self
            menu.addItem(turnOff)
        }

        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "Quit FocusShield", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    @objc private func openFromMenu() {
        showMainWindow()
    }

    @objc private func quickStart30() {
        _ = focusManager.turnOn(mode: "timed", durationMinutes: 30)
    }

    @objc private func quickStartUntilOff() {
        _ = focusManager.turnOn(mode: "until_off", durationMinutes: nil)
    }

    @objc private func quickTurnOff() {
        _ = focusManager.turnOffNormal()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    func showMainWindow() {
        if let window = mainWindow {
            NSApp.setActivationPolicy(.regular)
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let contentView = ContentView(focusManager: focusManager)
        let hosting = NSHostingController(rootView: contentView)
        let window = NSWindow(contentViewController: hosting)
        window.title = "FocusShield"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.setContentSize(NSSize(width: 500, height: 670))
        window.center()
        window.isReleasedWhenClosed = false
        window.delegate = self
        mainWindow = window

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        // Hide Dock icon when window closes; Menu Bar icon keeps FocusShield active!
        NSApp.setActivationPolicy(.accessory)
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
