import AppKit
import SwiftUI

final class BlockedPopupPresenter {
    private var panel: NSPanel?
    private var currentTargetName: String = ""

    func showBlockedPopup(targetName: String, focusManager: FocusManager) {
        currentTargetName = targetName

        if let existing = panel {
            let root = BlockedPopupView(
                targetName: targetName,
                focusManager: focusManager,
                onClose: { [weak self] in self?.close() }
            )
            existing.contentView = NSHostingView(rootView: root)
            existing.center()
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let newPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 320),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        newPanel.title = "Focus Mode"
        newPanel.titleVisibility = .hidden
        newPanel.titlebarAppearsTransparent = true
        newPanel.level = .floating
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        newPanel.isFloatingPanel = true
        newPanel.isReleasedWhenClosed = false
        newPanel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        newPanel.standardWindowButton(.zoomButton)?.isHidden = true

        let root = BlockedPopupView(
            targetName: targetName,
            focusManager: focusManager,
            onClose: { [weak self] in self?.close() }
        )
        newPanel.contentView = NSHostingView(rootView: root)
        newPanel.center()
        panel = newPanel

        NSApp.activate(ignoringOtherApps: true)
        newPanel.makeKeyAndOrderFront(nil)
    }

    func close() {
        panel?.orderOut(nil)
    }
}

struct BlockedPopupView: View {
    let targetName: String
    @ObservedObject var focusManager: FocusManager
    let onClose: () -> Void

    @State private var showKeyPrompt = false
    @State private var masterKeyInput = ""
    @State private var errorMessage: String?

    var body: some View {
        let lock = focusManager.lockStatus

        VStack(spacing: 0) {
            // Top indigo header bar
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "shield.lefthalf.filled")
                        .font(.system(size: 16, weight: .semibold))
                    Text("Focus Mode")
                        .font(.system(size: 15, weight: .bold))
                }
                .foregroundColor(.white)

                Spacer()

                Text(lock.locked ? "LOCKED · \(lock.clockString)" : (lock.expiredPendingOff ? "TIMER DONE · ON" : "FOCUS ON"))
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(lock.expiredPendingOff ? Color(red: 0.18, green: 0.44, blue: 0.34) : Color(red: 0.78, green: 0.24, blue: 0.17))
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 13)
            .background(Color(red: 0.11, green: 0.16, blue: 0.29))

            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Focus Mode is On")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundColor(Color(red: 0.11, green: 0.16, blue: 0.29))

                    HStack(spacing: 4) {
                        Text(targetName)
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .foregroundColor(Color(red: 0.78, green: 0.24, blue: 0.17))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color(red: 0.94, green: 0.92, blue: 0.89))
                            .overlay(Rectangle().stroke(Color(red: 0.81, green: 0.79, blue: 0.73), lineWidth: 1))
                        Text("is blocked while Focus Mode is active.")
                            .font(.system(size: 13))
                            .foregroundColor(Color(red: 0.30, green: 0.32, blue: 0.31))
                    }
                }

                // Session status box
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("SESSION STATUS")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(Color(red: 0.32, green: 0.34, blue: 0.33))
                        Spacer()
                        Text(lock.locked ? lock.clockString : (lock.expiredPendingOff ? "00:00" : "Until Off"))
                            .font(.system(size: 20, weight: .semibold, design: .monospaced))
                            .foregroundColor(Color(red: 0.11, green: 0.16, blue: 0.29))
                    }

                    Divider()

                    if lock.locked {
                        Text("Locked until \(lock.endTimeFormatted ?? "timer ends"). Stays on after expiry until you turn it off.")
                            .font(.system(size: 12))
                            .foregroundColor(Color(red: 0.30, green: 0.32, blue: 0.31))
                    } else if lock.expiredPendingOff {
                        Text("Timer complete. Focus Mode stays on until you turn it off.")
                            .font(.system(size: 12))
                            .foregroundColor(Color(red: 0.30, green: 0.32, blue: 0.31))
                    } else {
                        Text("Focus Mode stays active until you turn it off.")
                            .font(.system(size: 12))
                            .foregroundColor(Color(red: 0.30, green: 0.32, blue: 0.31))
                    }
                }
                .padding(12)
                .background(Color(red: 0.94, green: 0.92, blue: 0.89))
                .overlay(Rectangle().stroke(Color(red: 0.81, green: 0.79, blue: 0.73), lineWidth: 1))

                HStack(spacing: 10) {
                    Button(action: onClose) {
                        Text("OK, Back to Work")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(Color(red: 0.11, green: 0.16, blue: 0.29))
                            .foregroundColor(.white)
                    }
                    .buttonStyle(.plain)

                    if !lock.locked {
                        Button {
                            _ = focusManager.turnOffNormal()
                            onClose()
                        } label: {
                            Text("Turn Off")
                                .font(.system(size: 13, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(Color.white)
                                .foregroundColor(Color(red: 0.11, green: 0.16, blue: 0.29))
                                .overlay(Rectangle().stroke(Color(red: 0.75, green: 0.72, blue: 0.66), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }

                if lock.locked {
                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                showKeyPrompt.toggle()
                                errorMessage = nil
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "lock.fill")
                                    .font(.system(size: 11))
                                Text("Turn off early with Master Key")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(Color.clear)
                            .foregroundColor(Color(red: 0.32, green: 0.34, blue: 0.33))
                            .overlay(Rectangle().stroke(Color(red: 0.78, green: 0.76, blue: 0.70), lineWidth: 1))
                        }
                        .buttonStyle(.plain)

                        if showKeyPrompt {
                            HStack(spacing: 8) {
                                SecureField("Enter Master Key", text: $masterKeyInput)
                                    .textFieldStyle(.roundedBorder)
                                    .onSubmit(submitOverride)

                                Button("Unlock", action: submitOverride)
                                    .buttonStyle(.borderedProminent)
                                    .tint(Color(red: 0.78, green: 0.24, blue: 0.17))
                            }

                            if let errorMessage {
                                Text(errorMessage)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(Color(red: 0.62, green: 0.17, blue: 0.11))
                            }
                        }
                    }
                }
            }
            .padding(18)
            .background(Color(red: 0.97, green: 0.96, blue: 0.93))
        }
        .frame(width: 420)
    }

    private func submitOverride() {
        let res = focusManager.turnOffWithMasterKey(masterKeyInput)
        if res.ok {
            masterKeyInput = ""
            errorMessage = nil
            onClose()
        } else {
            errorMessage = res.error ?? "Incorrect Master Key."
        }
    }
}
