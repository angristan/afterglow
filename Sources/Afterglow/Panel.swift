import SwiftUI

private extension View {
    @ViewBuilder func pickerField() -> some View {
        let field = labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            field.buttonSizing(.flexible)
        } else {
            field
        }
        #else
        field
        #endif
    }
}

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
            }.pickerField()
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
            }.pickerField()
        }
    }
}

struct PresetPicker: View {
    let session: Session

    var body: some View {
        Picker("Preset", selection: Binding(get: { session.preset }, set: {
            if let preset = $0 { session.apply(preset) }
        })) {
            if session.preset == nil { Text("Custom").tag(Session.Preset?.none) }
            ForEach(Session.Preset.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
        }
    }
}

struct Panel: View {
    @Bindable var session: Session
    let showSetup: () -> Void
    let showMain: () -> Void
    @Environment(\.openSettings) private var openSettings

    private func windowAction(_ action: @escaping () -> Void) -> () -> Void {
        {
            session.preview.anchor?.window?.orderOut(nil)
            action()
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                Group {
                    if session.busy && !session.running && session.manual == nil {
                        ProgressView().controlSize(.mini)
                    } else {
                        Circle().fill(indicator).frame(width: 8, height: 8)
                    }
                }
                .frame(width: 16).accessibilityHidden(true)
                Text(summary).font(.callout.weight(.medium)).lineLimit(1).help(summary)
                Spacer(minLength: 0)
                Menu {
                    Button("Settings…", systemImage: "gearshape", action: windowAction {
                        NSApp.activate()
                        openSettings()
                    }).keyboardShortcut(",")
                    Divider()
                    Button("Set Up Afterglow…", systemImage: "wrench.and.screwdriver", action: windowAction(showSetup))
                        .disabled(session.busy || session.areaEditorOpen || session.manual != nil)
                    Button("Reconnect Bridge", systemImage: "arrow.clockwise") { session.reconnect() }
                        .disabled(session.address.isEmpty || session.busy || session.configuring || session.manual != nil)
                    Divider()
                    Button("Quit Afterglow", systemImage: "power") { NSApp.terminate(nil) }.keyboardShortcut("q")
                } label: {
                    Image(systemName: "ellipsis.circle").font(.title3)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("Afterglow options")
            }
            .frame(height: 20)

            VStack(spacing: 8) {
                Group {
                    if session.areas.isEmpty {
                        HStack(spacing: 10) {
                            Label("Area", systemImage: "lightbulb.2").frame(width: 98, alignment: .leading)
                            if session.connected {
                                Button("New Area…", action: windowAction {
                                    showMain()
                                    session.beginLayout(new: true)
                                })
                            } else {
                                Button("Set Up a Hue Bridge…", action: windowAction(showSetup))
                            }
                            Spacer(minLength: 0)
                        }
                    } else {
                        AreaPicker(session: session)
                    }
                    DisplayPicker(session: session)
                }.disabled(session.busy)
                HStack(spacing: 10) {
                    Label("Preset", systemImage: "slider.horizontal.3").frame(width: 98, alignment: .leading)
                    PresetPicker(session: session).pickerField()
                }
            }.disabled(session.configuring)

            if session.failed {
                ErrorNotice(session: session).frame(height: 154)
            } else {
                LightMap(preview: session.preview, channels: session.previewChannels, layout: session.area?.layout,
                         names: session.lightNames, zeroBrightness: session.brightness == 0, control: manualAction)
                    .id(session.selected).frame(height: 154)
            }
            SyncAdjustments(session: session, compact: true).disabled(session.configuring)
            SyncActions(session: session).frame(height: 28)
            Divider()
            Button(action: windowAction(showMain)) {
                Text(session.setupOpen ? "Return to Setup" : "Open Afterglow…")
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .trailing) { Text("⌘O").foregroundStyle(.secondary).accessibilityHidden(true) }
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).keyboardShortcut("o")
        }
        .padding(16).frame(width: 346)
        .background(PanelAnchor(preview: session.preview))
    }

    private var indicator: Color {
        if session.failed { return .orange }
        if session.running || session.roomPreview { return .green }
        return session.areas.isEmpty ? .secondary : .accentColor
    }

    private var summary: String {
        if session.roomPreview { return "Previewing layout" }
        if session.areaEditorOpen { return session.busy ? "Saving area…" : "Editing area" }
        if session.failed { return "Needs attention" }
        if session.setupOpen { return "Setting up" }
        if session.manual != nil && session.showingCachedLights { return "Couldn’t refresh · Last known values" }
        if session.manual != nil { return "Manual control · \(session.area?.name ?? "")" }
        if session.busy { return session.status }
        if session.areas.isEmpty { return "No area connected" }
        return session.area == nil ? "Choose an area" : "Bridge connected"
    }

    private var manualAction: ((String?) -> Void)? {
        guard !session.busy, !session.configuring, session.area != nil else { return nil }
        return { service in
            windowAction(showMain)()
            session.openControls(service: service)
        }
    }
}

struct ErrorNotice: View {
    let session: Session
    var body: some View {
        HStack {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
            ScrollView {
                Text(session.status).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
            }
            Button("Dismiss", systemImage: "xmark.circle") { session.dismissError() }
                .labelStyle(.iconOnly).buttonStyle(.plain)
        }
    }
}

struct SyncActions: View {
    let session: Session

    var body: some View {
        if session.running {
            Button { session.stop() } label: {
                Label(stopLabel, systemImage: "stop.fill").frame(maxWidth: .infinity)
            }.controlSize(.large).keyboardShortcut(.cancelAction)
        } else {
            HStack(spacing: 10) {
                Button { session.startCapture(preview: true) } label: {
                    Label("Preview Only", systemImage: "eye")
                        .frame(maxWidth: session.area == nil ? .infinity : nil)
                }
                .help("Preview screen colors without changing your lights.")
                .accessibilityHint("Shows colors on the map without changing your lights.")
                if session.area != nil {
                    Button { session.startCapture(preview: false) } label: {
                        Label("Start Sync", systemImage: "play.fill")
                            .frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent)
                }
            }.controlSize(.large).disabled(session.busy || session.configuring)
        }
    }

    private var stopLabel: String {
        switch session.activity {
        case .preview: "Stop Preview"
        case .test: "Stop Test"
        default: "Stop Sync"
        }
    }

}

struct SyncAdjustments: View {
    @Bindable var session: Session
    var compact = false

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
            adjustment(compact ? "Brightness" : "Sync brightness", icon: "sun.max", value: $session.brightness, range: 0...1,
                       low: "Off", high: "Full",
                       readout: session.brightness.formatted(.percent.precision(.fractionLength(0))))
            adjustment(compact ? "Speed" : "Transition speed", icon: "waveform", value: $session.responsiveness, range: 0.05...1,
                       low: "Smooth", high: "Instant")
                .help("Increase speed to follow screen colors faster, or lower it to soften sudden changes.")
        }
    }

    private func adjustment(_ title: String, icon: String, value: Binding<Float>, range: ClosedRange<Float>,
                            low: String, high: String, readout: String? = nil) -> some View {
        GridRow(alignment: compact ? .center : .top) {
            HStack(spacing: 7) {
                Image(systemName: icon).frame(width: 16)
                Text(title)
            }.frame(width: compact ? 98 : nil, alignment: .leading)
            if compact {
                Slider(value: value, in: range).accessibilityLabel(title)
                Text(value.wrappedValue.formatted(.percent.precision(.fractionLength(0))))
                    .monospacedDigit().foregroundStyle(.secondary).frame(width: 42, alignment: .trailing)
            } else {
                VStack(spacing: 2) {
                    Slider(value: value, in: range).accessibilityLabel(title)
                    HStack {
                        Text(low)
                        Spacer()
                        Text(high)
                    }
                    .overlay {
                        if let readout { Text(readout).monospacedDigit() }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}
