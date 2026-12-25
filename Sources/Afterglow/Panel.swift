import SwiftUI

struct DisplayPicker: View {
    @Bindable var session: Session
    @State private var displays = NSScreen.screens

    var body: some View {
        HStack(spacing: 10) {
            Label("Display", systemImage: "display").frame(width: 98, alignment: .leading)
            Picker("Display", selection: $session.display) {
                if !displays.contains(where: { $0.displayID == session.display }) {
                    Text("Display disconnected").tag(session.display)
                }
                ForEach(displays, id: \.self) { screen in
                    if let id = screen.displayID { Text(screen.localizedName).tag(id) }
                }
            }.labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear { displays = NSScreen.screens }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            displays = NSScreen.screens
        }
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[.init("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}

struct AreaPicker: View {
    @Bindable var session: Session

    var body: some View {
        HStack(spacing: 10) {
            Label("Area", systemImage: "lightbulb.2").frame(width: 98, alignment: .leading)
            Picker("Area", selection: $session.selected) {
                if session.selected == nil { Text("Choose an area").tag(UUID?.none) }
                ForEach(session.areas) { area in Text(area.name).tag(Optional(area.id)) }
            }.labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct Panel: View {
    @Bindable var session: Session
    let showSetup: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 9) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().frame(width: 42, height: 42).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Afterglow").font(.headline)
                    HStack(spacing: 5) {
                        if session.busy && !session.running {
                            ProgressView().controlSize(.mini)
                        } else {
                            Circle().fill(indicator).frame(width: 7, height: 7)
                        }
                        Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer()
                Menu {
                    Button("Set Up Afterglow…", systemImage: "gearshape", action: showSetup)
                        .disabled(session.busy)
                    Button("Reconnect Bridge", systemImage: "arrow.clockwise") { session.reconnect() }
                        .disabled(session.address.isEmpty || session.busy || session.setupOpen)
                    Button("Test Lights", systemImage: "lightbulb.max") {
                        session.perform { try await session.testLights() }
                    }.disabled(session.area == nil || session.busy || session.setupOpen)
                    Divider()
                    Button("Quit Afterglow", systemImage: "power") { NSApp.terminate(nil) }.keyboardShortcut("q")
                } label: {
                    Image(systemName: "ellipsis.circle").font(.title3)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("Afterglow options")
            }

            if session.setupOpen {
                Button("Return to Setup", action: showSetup).frame(maxWidth: .infinity)
            } else {
                controls
            }
        }
        .padding(16).frame(width: 346)
        .background(PanelAnchor(preview: session.preview))
    }

    private var indicator: Color {
        if session.failed { return .orange }
        if session.running { return .green }
        return session.areas.isEmpty ? .secondary : .accentColor
    }

    private var summary: String {
        if session.failed { return "Needs attention" }
        if session.setupOpen { return "Setting up" }
        if session.busy { return session.status }
        if session.areas.isEmpty { return "No area connected" }
        return session.area == nil ? "Choose an area" : "Bridge connected"
    }

    @ViewBuilder private var controls: some View {
        if session.failed || (!session.busy && session.areas.isEmpty && !session.address.isEmpty) {
            Text(session.status).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if session.areas.isEmpty && !session.busy {
            Button(action: showSetup) {
                Label("Set Up a Hue Bridge", systemImage: "plus.circle").frame(maxWidth: .infinity)
            }.controlSize(.large).buttonStyle(.borderedProminent)
        }
        VStack(spacing: 8) {
            DisplayPicker(session: session)
            if !session.areas.isEmpty { AreaPicker(session: session) }
        }.disabled(session.busy)
        Divider()
        adjustment("Brightness", icon: "sun.max", value: $session.brightness, range: 0...1)
        adjustment("Response", icon: "waveform", value: $session.responsiveness, range: 0.05...1)
            .help("Higher values make the lights follow color changes faster.")
        SwatchStrip(preview: session.preview)
        if session.running {
            Button { session.stop() } label: {
                Label(stopLabel, systemImage: "stop.fill").frame(maxWidth: .infinity)
            }.controlSize(.large).keyboardShortcut(.cancelAction)
        } else {
            HStack(spacing: 10) {
                Button {
                    session.perform { try await session.start(preview: true) }
                } label: {
                    Label("Preview", systemImage: "eye").frame(maxWidth: .infinity)
                }.help("Preview screen colors without changing your lights.")
                if !session.areas.isEmpty {
                    Button {
                        session.perform { try await session.start(preview: false) }
                    } label: {
                        Label("Start Sync", systemImage: "play.fill").frame(maxWidth: .infinity)
                    }.disabled(session.area == nil).buttonStyle(.borderedProminent)
                }
            }.controlSize(.large).disabled(session.busy)
        }
    }

    private var stopLabel: String {
        switch session.activity {
        case .preview: "Stop Preview"
        case .test: "Stop Test"
        default: "Stop Sync"
        }
    }

    private func adjustment(_ name: String, icon: String, value: Binding<Float>,
                            range: ClosedRange<Float>) -> some View {
        HStack(spacing: 10) {
            Label(name, systemImage: icon).frame(width: 98, alignment: .leading)
            Slider(value: value, in: range).accessibilityLabel(name)
            Text(value.wrappedValue.formatted(.percent.precision(.fractionLength(0))))
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .frame(width: 38, alignment: .trailing)
        }
    }
}
