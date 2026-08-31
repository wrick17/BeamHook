import AppKit
import SwiftUI
import BeamhookKit

private enum SettingsMetrics {
    /// Inset applied to both tabs, so a row's text and its trailing control sit
    /// the same distance from their respective window edges.
    static let contentInset: CGFloat = 20
}

/// Beamhook's settings. Presented in a real window by `SettingsWindow` — never a
/// sheet, which would dismiss the menu-bar popover it was opened from.
struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettingsTab()
                .tabItem { Label("General", systemImage: "gearshape") }
            AppsSettingsTab()
                .tabItem { Label("Apps", systemImage: "square.grid.2x2") }
            ShortcutsSettingsTab()
                .tabItem { Label("Shortcuts", systemImage: "command") }
        }
        .padding(20)
        // Min/ideal rather than a fixed size: the window's style mask now
        // includes `.resizable`, and a hard-fixed frame here would leave it
        // draggable but visually inert. The Apps tab's list is the one that
        // actually benefits — it only fits ~5 rows at the original 300pt.
        .frame(minWidth: 440, idealWidth: 440, minHeight: 300, idealHeight: 300)
    }
}

private struct ShortcutsSettingsTab: View {
    @EnvironmentObject var state: AppState
    @State private var recordingTargetID: String?
    @State private var conflictMessage: String?
    @State private var eventMonitor: Any?

    private var installedApps: [AppDefinition] {
        state.availableApps.filter { state.isInstalled(bundleID: $0.bundleID) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Switch the media-key target from anywhere.")
                .font(.callout)
                .foregroundStyle(.secondary)

            List(installedApps) { app in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(app.displayName)
                        Spacer()
                        Button(recordingTargetID == app.id
                               ? "Press shortcut…"
                               : state.targetShortcuts[app.id]?.displayValue ?? "Record") {
                            if recordingTargetID == app.id { stopRecording() }
                            else { startRecording(for: app.id) }
                        }
                        .frame(minWidth: 100)
                        .accessibilityLabel("Shortcut for \(app.displayName)")
                        .accessibilityValue(shortcutValue(for: app.id))
                        .accessibilityHint(recordingTargetID == app.id
                                           ? "Press the shortcut now, or press Escape to cancel."
                                           : "Records a global shortcut for this target.")

                        Button("Clear") {
                            if recordingTargetID == app.id { stopRecording() }
                            state.clearShortcut(for: app.id)
                            conflictMessage = nil
                        }
                        .disabled(state.targetShortcuts[app.id] == nil
                                  && recordingTargetID != app.id)
                        .accessibilityLabel("Clear shortcut for \(app.displayName)")
                        .accessibilityHint("Removes the current shortcut.")
                    }
                    if recordingTargetID == app.id, let conflictMessage {
                        Text(conflictMessage)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }

            Text("Shortcuts must include Command, Control, or Option. Re-record after changing keyboard layout.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 12)
        .padding(.horizontal, SettingsMetrics.contentInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onDisappear { stopRecording() }
    }

    private func shortcutValue(for targetID: String) -> String {
        if recordingTargetID == targetID { return "Recording" }
        return state.targetShortcuts[targetID]?.displayValue ?? "Not set"
    }

    private func startRecording(for targetID: String) {
        stopRecording()
        recordingTargetID = targetID
        conflictMessage = nil
        state.setShortcutRecording(true)
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { record(event) }
            return nil
        }
    }

    private func record(_ event: NSEvent) {
        guard let targetID = recordingTargetID else { return }
        if event.keyCode == 53 {
            stopRecording()
            return
        }

        let shortcut = TargetShortcut(
            keyCode: event.keyCode,
            modifiers: UInt64(event.modifierFlags.rawValue),
            keyLabel: keyLabel(for: event)
        )
        switch state.assignShortcut(shortcut, to: targetID) {
        case .saved:
            stopRecording()
        case .invalidModifiers:
            conflictMessage = "Include Command, Control, or Option."
        case .duplicate(let existingTargetID):
            let name = state.availableApps.first { $0.id == existingTargetID }?.displayName
                ?? "another app"
            conflictMessage = "Already used for \(name)."
        }
    }

    private func stopRecording() {
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
        eventMonitor = nil
        recordingTargetID = nil
        conflictMessage = nil
        state.setShortcutRecording(false)
    }

    private func keyLabel(for event: NSEvent) -> String {
        switch event.keyCode {
        case 36: return "Return"
        case 48: return "Tab"
        case 49: return "Space"
        case 51: return "Delete"
        case 117: return "Forward Delete"
        case 123: return "←"
        case 124: return "→"
        case 125: return "↓"
        case 126: return "↑"
        default:
            let label = event.charactersIgnoringModifiers?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .uppercased()
            if let label, !label.isEmpty { return label }
            return "Key \(event.keyCode)"
        }
    }
}

private extension TargetShortcut {
    var displayValue: String {
        let flags = NSEvent.ModifierFlags(rawValue: UInt(modifiers))
        return [
            flags.contains(.control) ? "⌃" : "",
            flags.contains(.option) ? "⌥" : "",
            flags.contains(.shift) ? "⇧" : "",
            flags.contains(.command) ? "⌘" : "",
            keyLabel,
        ].joined()
    }
}

private struct GeneralSettingsTab: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            settingRow(
                title: "Launch at login",
                isOn: Binding(get: { state.loginItemEnabled },
                              set: { state.setLoginItem($0) }))

            settingRow(
                title: "Launch the hooked app on play/pause",
                caption: "Starts the app if it isn't running.",
                isOn: Binding(get: { state.launchTargetOnPlay },
                              set: { state.setLaunchTargetOnPlay($0) }))

            settingRow(
                title: "Show an overlay on play/pause",
                caption: "Flashes the app the keys reached, like the volume overlay.",
                isOn: Binding(get: { state.showPlayPauseHUD },
                              set: { state.setShowPlayPauseHUD($0) }))

            Spacer()
        }
        .padding(.top, 12)
        .padding(.horizontal, SettingsMetrics.contentInset)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Label (plus optional caption) on the left, switch pinned to the trailing
    /// edge — so every row's switch lands on the same vertical line regardless of
    /// how long its label is. A plain `Toggle` sizes to its content instead, which
    /// left each switch wherever its own text happened to end.
    private func settingRow(title: String,
                            caption: String? = nil,
                            isOn: Binding<Bool>) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                if let caption {
                    Text(caption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
        }
    }
}

private struct AppsSettingsTab: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Button {
                    AddAppWindow.shared.show(state: state)
                } label: {
                    Label("Add an app…", systemImage: "plus")
                }
                Text("(experimental)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            let custom = state.availableApps.filter { !$0.isBuiltIn }
            if custom.isEmpty {
                Text("No custom apps yet.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                List(custom) { app in
                    HStack {
                        Text(app.displayName)
                        Spacer()
                        Button(role: .destructive) {
                            removeCustom(app)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .help("Remove \(app.displayName)")
                    }
                }
            }

            Spacer()
        }
        .padding(.top, 12)
        .padding(.horizontal, SettingsMetrics.contentInset)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func removeCustom(_ app: AppDefinition) {
        var defs = state.store.loadUserDefined()
        defs.removeAll { $0.id == app.id }
        state.store.saveUserDefined(defs)
        state.clearShortcut(for: app.id)
        state.reloadApps()
        if state.selectedTargetID == app.id {
            state.setTarget(nil)
        }
    }
}
