import SwiftUI

struct SetupView: View {
    private enum Step: Int, CaseIterable {
        case welcome, screen, bridge, lights, finish
    }

    @Bindable var session: Session
    let close: (Bool) -> Void
    @AppStorage("requestedScreenAccess") private var requestedAccess = false
    @State private var step: Step = .welcome
    @State private var authorized = false
    @State private var showFingerprint = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 18) {
                    switch step {
                    case .welcome: welcome
                    case .screen: screen
                    case .bridge: bridge
                    case .lights: lights
                    case .finish: finish
                    }
                    if step == .bridge || step == .lights {
                        if session.busy {
                            HStack {
                                ProgressView().controlSize(.small)
                                Text(session.status)
                            }
                        } else if session.failed || session.identity == nil {
                            Text(session.status)
                                .foregroundStyle(session.failed ? Color.orange : .secondary)
                                .textSelection(.enabled).multilineTextAlignment(.center)
                        }
                    }
                }
                .frame(maxWidth: .infinity).padding(.horizontal, 40).padding(.vertical, 26)
            }
            Divider()
            HStack(spacing: 12) {
                if step != .welcome && step != .finish {
                    Button("Back") {
                        if step == .bridge && session.identity != nil {
                            session.identity = nil
                            showFingerprint = false
                        } else {
                            step = Step(rawValue: step.rawValue - 1) ?? .welcome
                        }
                    }.disabled(session.busy)
                }
                if step != .finish {
                    Button("Set Up Later", action: complete).buttonStyle(.plain)
                        .foregroundStyle(.secondary).disabled(session.busy)
                }
                Spacer()
                if session.activity == .test {
                    Button("Stop Test") { session.stop() }
                } else {
                    primaryAction.disabled(session.busy)
                        .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                }
            }
            .controlSize(.large).padding(20)
            .overlay {
                ProgressView(value: Double(step.rawValue + 1), total: Double(Step.allCases.count))
                    .progressViewStyle(Steps(current: step.rawValue, count: Step.allCases.count))
                    .accessibilityLabel("Setup progress")
                    .allowsHitTesting(false)
                    .opacity(step == .screen && !authorized ? 0 : 1)
            }
        }
        .frame(width: 520, height: 508)
        .onAppear {
            if requestedAccess { step = .screen }
            refreshAccess()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshAccess()
        }
        .onChange(of: step) { _, _ in refreshAccess() }
    }

    private var welcome: some View {
        VStack(spacing: 18) {
            Image(nsImage: NSApp.applicationIconImage).resizable()
                .frame(width: 136, height: 136).accessibilityHidden(true)
            title("Welcome to Afterglow", "Match your Hue lights to the colors on your Mac.")
            VStack(alignment: .leading, spacing: 14) {
                Label("Choose a display and allow screen recording.", systemImage: "display")
                Label("Connect a Hue Bridge on your local network.", systemImage: "network")
                Label("Choose or create an entertainment area.", systemImage: "lightbulb.2")
            }
            .labelStyle(.titleAndIcon).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading).padding(18)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 16))
        }
    }

    private var screen: some View {
        VStack(spacing: 18) {
            symbol("display")
            title("Choose your display", "Afterglow samples colors while you preview or sync. Frames stay in memory on your Mac. Audio is off.")
            DisplayPicker(session: session)
            HStack {
                Label(authorized ? "Screen recording allowed" : "Screen recording required",
                      systemImage: authorized ? "checkmark.circle.fill" : "lock")
                Spacer()
                if !authorized && requestedAccess {
                    Button("Check Again", action: refreshAccess)
                }
            }
            if requestedAccess && !authorized {
                Text("Enable Afterglow in Privacy & Security → Screen & System Audio Recording. If macOS asks, quit and reopen Afterglow.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Some streaming services block playback during screen capture. Stop syncing to resume playback.")
                .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var bridge: some View {
        if let identity = session.identity {
            symbol("button.programmable")
            title("Press the bridge button", "Check the ID on your bridge, press the large round button, then click Pair Bridge.")
            Text(identity.id).font(.title2.monospaced()).textSelection(.enabled)
            DisclosureGroup("Certificate fingerprint (SHA-256)", isExpanded: $showFingerprint) {
                Text(identity.fingerprint).font(.caption.monospaced()).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }.foregroundStyle(.secondary)
        } else {
            symbol("network")
            title("Connect your Hue Bridge", "Allow local network access when prompted. Find a bridge on your network or enter its IP address.")
            HStack {
                TextField("Bridge IPv4 address", text: $session.address)
                    .textFieldStyle(.roundedBorder).accessibilityLabel("Bridge IPv4 address")
                Button("Find Bridges") { session.perform { try await session.discover() } }
            }.controlSize(.large).disabled(session.busy)
            if session.discovered.count > 1 {
                Picker("Nearby bridges", selection: $session.address) {
                    if !session.discovered.contains(session.address) {
                        Text("Manual address").tag(session.address)
                    }
                    ForEach(session.discovered, id: \.self) { Text($0).tag($0) }
                }.disabled(session.busy)
            }
            if !session.address.isEmpty && (session.failed || session.connected) {
                HStack {
                    if session.connected {
                        Button("Refresh Areas") { connect() }
                    }
                    Button("Pair Again…") { connect(repair: true) }
                }.disabled(session.busy)
            }
        }
    }

    private var lights: some View {
        VStack(spacing: 18) {
            symbol("lightbulb.2")
            title("Choose your lights", "Select an entertainment area. You can change the light positions later in Edit Layout.")
            AreaPicker(session: session).disabled(session.busy)
            Button("Test Lights") {
                session.perform { try await session.testLights() }
            }.controlSize(.large).disabled(session.busy || session.area == nil)
            Text("The optional test cycles through red, green and blue for three seconds at up to 25% brightness. Stop other Hue sync apps before testing.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
    }

    private var finish: some View {
        VStack(spacing: 22) {
            Image(nsImage: NSApp.applicationIconImage).resizable()
                .frame(width: 108, height: 108).accessibilityHidden(true)
            title("Ready to sync", "Afterglow will remember your display and \(session.area?.name ?? "entertainment area").")
            HStack(spacing: 8) {
                Image(nsImage: MenuIcon.resting)
                Text("Find Afterglow in your menu bar.").font(.headline)
            }
            Text("Choose Open Afterglow to preview colors or edit your layout. Start Sync keeps running when you close the window. Choose Stop Sync to end screen capture.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var primaryAction: some View {
        switch step {
        case .welcome:
            Button("Get Started") { step = .screen }
        case .screen:
            if authorized {
                Button("Continue") { step = .bridge }
                    .disabled(!NSScreen.screens.contains { $0.displayID == session.display })
            } else if requestedAccess {
                Button("Open System Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                        NSWorkspace.shared.open(url)
                    }
                }
            } else {
                Button("Allow Screen Recording") {
                    requestedAccess = true
                    authorized = CGRequestScreenCaptureAccess()
                    if authorized { requestedAccess = false }
                }
            }
        case .bridge:
            if session.identity != nil {
                Button("Pair Bridge") {
                    session.perform {
                        try await session.pair()
                        if !session.areas.isEmpty { step = .lights }
                    }
                }
            } else if !session.areas.isEmpty {
                Button("Continue") { step = .lights }
            } else if session.connected {
                Button("New Area…") { finishSetup(createArea: true) }
            } else {
                Button("Connect") { connect() }.disabled(session.address.isEmpty)
            }
        case .lights:
            Button("Continue") { step = .finish }.disabled(session.area == nil)
        case .finish:
            Button("Done", action: complete)
        }
    }

    private func connect(repair: Bool = false) {
        session.perform {
            try await session.connect(repair: repair)
            if !session.areas.isEmpty { step = .lights }
        }
    }

    private func complete() {
        finishSetup(createArea: false)
    }

    private func finishSetup(createArea: Bool) {
        requestedAccess = false
        UserDefaults.standard.set(true, forKey: "setupComplete")
        close(createArea)
    }

    private func refreshAccess() {
        guard step == .screen else { return }
        authorized = CGPreflightScreenCaptureAccess()
        if authorized { requestedAccess = false }
    }

    private func title(_ text: String, _ detail: String) -> some View {
        VStack(spacing: 9) {
            Text(text).font(.system(size: 26, weight: .semibold, design: .rounded))
            Text(detail).font(.body).foregroundStyle(.secondary)
        }.multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 44, weight: .medium))
            .foregroundStyle(LinearGradient(colors: [.orange, .pink, .purple], startPoint: .top, endPoint: .bottom))
            .frame(height: 76).accessibilityHidden(true)
    }
}

private struct Steps: ProgressViewStyle {
    let current: Int
    let count: Int

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            ForEach(0..<count, id: \.self) { i in
                Capsule()
                    .fill(i <= current ? Color.accentColor : Color.secondary.opacity(0.25))
                    .frame(width: i == current ? 16 : 6, height: 6)
            }
        }
    }
}
