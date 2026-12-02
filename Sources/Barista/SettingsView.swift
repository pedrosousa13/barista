import SwiftUI
import ServiceManagement
import BaristaCore

/// Barista's settings window: preferences that do not change while you
/// work, kept out of the popover.
struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var updater: Updater
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    /// A fixed height when the full form would not fit on screen; the form
    /// then scrolls. Nil sizes the window to the whole form.
    var height: CGFloat?

    var body: some View {
        Form {
            Section("General") {
                Toggle("Open at login", isOn: Binding(get: { opensAtLogin }, set: setOpensAtLogin))
                Toggle(isOn: Binding(get: { model.notifiesOnFinish }, set: model.setNotifiesOnFinish)) {
                    Text("Notify when an agent finishes")
                    Text("After an agent works for at least a minute and starts waiting for you.")
                }
                if model.notificationsBlocked {
                    HStack(alignment: .firstTextBaseline) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text("macOS isn't allowing Barista's notifications. Turn them on in System Settings › Notifications. A managed work Mac can block them.")
                            .font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                HStack {
                    if model.notificationsBlocked {
                        Button("Open Notification Settings") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                    Spacer()
                    Button("Send test notification") { model.sendTestNotification() }
                }
            }

            Section("Updates") {
                Toggle("Check for updates automatically",
                       isOn: Binding(get: { updater.automaticallyChecks }, set: updater.setAutomaticallyChecks))
                HStack {
                    Text("Barista \(Updater.currentVersion)")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Check for Updates…") { updater.checkForUpdates() }
                }
            }

            Section("Menu bar icon") {
                HStack(spacing: 10) {
                    ForEach(GlyphStyle.allCases) { style in
                        glyphTile(style)
                    }
                }
                .padding(.vertical, 4)
            }

            Section {
                ForEach(model.rules.filter { $0.kind == .whileAgentWorking }) { rule in
                    ruleToggle(rule)
                }
            } header: {
                Text("Agents")
            } footer: {
                Text("Barista keeps the Mac awake while a switched-on agent is working.")
                    .foregroundStyle(.secondary)
            }

            Section {
                ForEach(model.rules.filter { $0.kind == .whileProcessRuns }) { rule in
                    ruleToggle(rule)
                }
            } header: {
                Text("Batch jobs")
            } footer: {
                Text("Long-running tools. Barista keeps the Mac awake until they exit.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .modifier(SettingsHeight(height: height))
        .onAppear { opensAtLogin = SMAppService.mainApp.status == .enabled }
    }

    /// A large, clickable preview of one menu bar glyph.
    private func glyphTile(_ style: GlyphStyle) -> some View {
        let selected = model.glyphStyle == style
        return Button {
            model.setGlyphStyle(style)
        } label: {
            VStack(spacing: 6) {
                Group {
                    if let image = GlyphRenderer.image(style, .active) {
                        Image(nsImage: image)
                    } else {
                        Image(systemName: "cup.and.saucer.fill").font(.system(size: 15))
                    }
                }
                .frame(width: 44, height: 32)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
                Text(style.displayName)
                    .font(.system(size: 10.5))
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(6)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 10).fill(selected ? Color.accentColor.opacity(0.14) : .clear))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(style.displayName))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func ruleToggle(_ rule: Rule) -> some View {
        Toggle(isOn: Binding(get: { rule.enabled }, set: { model.setRule(id: rule.id, enabled: $0) })) {
            Text(rule.displayName)
            Text(agentNote(rule))
        }
    }

    private func agentNote(_ rule: Rule) -> String {
        switch rule.kind {
        case .whileAgentWorking:
            let running = model.sessions.filter { $0.ruleID == rule.id }.count
            if running > 0 { return "\(running) session\(running == 1 ? "" : "s") running" }
            return model.installedAgentRuleIDs.contains(rule.id) ? "Installed" : "Not found on this Mac"
        case .whileProcessRuns:
            return model.runningBatchRuleIDs.contains(rule.id) ? "Running now" : "Not running"
        }
    }

    /// Backed by the system Login Items list, so it stays in step with
    /// System Settings > General > Login Items.
    private func setOpensAtLogin(_ on: Bool) {
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSLog("Barista: could not change open at login: \(error)")
        }
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }
}

private struct SettingsHeight: ViewModifier {
    let height: CGFloat?

    func body(content: Content) -> some View {
        if let height {
            content.frame(height: height)
        } else {
            content.fixedSize(horizontal: false, vertical: true)
        }
    }
}
