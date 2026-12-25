import SwiftUI
import ServiceManagement

struct Preferences: View {
    @Bindable var session: Session
    @Bindable var mac: MacIntegration

    var body: some View {
        TabView {
            Form {
                Section("Screen colors") {
                    PresetPicker(session: session)
                    percentage("Saturation", $session.saturation, maximum: 2)
                    percentage("Minimum brightness", $session.minimum, maximum: 1)
                    Text("The minimum is a fraction of sync brightness. Black frames use neutral white at that level.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Section("Next sync") {
                    Toggle("Prioritize screen edges", isOn: $session.preferEdges)
                    Toggle("Ignore black bars around videos", isOn: $session.detectBars)
                    Toggle("Restore light settings when sync stops", isOn: $session.restoreLights)
                }
            }
            .tabItem { Label("Sync", systemImage: "display") }
            Form {
                Section {
                    Toggle("Launch at login", isOn: Binding(get: {
                        mac.loginStatus == .enabled || mac.loginStatus == .requiresApproval
                    }, set: { mac.setLogin($0) }))
                    if mac.loginStatus == .requiresApproval {
                        Button("Approve in Login Items…") { SMAppService.openSystemSettingsLoginItems() }
                    }
                    Toggle("Toggle sync with ⌃⌥⌘S", isOn: Binding(
                        get: { mac.shortcutEnabled }, set: { mac.setShortcut($0) }
                    ))
                    Text("In Shortcuts, search for Afterglow to start, stop, or toggle sync.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Section("Automatic sync") {
                    Text("Start when one of these apps fills the selected display. Stop when it leaves fullscreen or loses focus.")
                        .font(.callout).foregroundStyle(.secondary)
                    ForEach(mac.apps.keys.sorted(), id: \.self) { id in
                        HStack {
                            Text(mac.apps[id] ?? id).help(id)
                            Spacer()
                            Button("Remove", systemImage: "minus.circle") { mac.removeApp(id) }
                                .labelStyle(.iconOnly).buttonStyle(.borderless)
                        }
                    }
                    Button("Add Apps…", systemImage: "plus", action: mac.addApps)
                }
            }
            .tabItem { Label("Automation", systemImage: "bolt") }
        }
        .formStyle(.grouped).frame(width: 480, height: 408)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            mac.loginStatus = SMAppService.mainApp.status
        }
        .alert("Afterglow Settings", isPresented: Binding(get: { mac.error != nil }, set: { if !$0 { mac.error = nil } })) {
            Button("OK") {}
        } message: { Text(mac.error ?? "") }
    }

    private func percentage(_ title: String, _ value: Binding<Float>, maximum: Float) -> some View {
        LabeledContent(title) {
            Slider(value: value, in: 0...maximum).frame(width: 155).accessibilityLabel(title)
            Text(value.wrappedValue.formatted(.percent.precision(.fractionLength(0))))
                .monospacedDigit().frame(width: 47, alignment: .trailing)
        }
    }
}
