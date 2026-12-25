import AfterglowCore
import SwiftUI

struct MainWindow: View {
    @Bindable var session: Session
    let showSetup: () -> Void

    var body: some View {
        Group {
            if session.areaEditorOpen {
                AreaEditor(session: session, close: session.endLayout)
            } else {
                RoomDashboard(session: session, showSetup: showSetup)
                    .disabled(session.setupOpen)
            }
        }
        .frame(width: 864, height: 650)
    }
}

private struct RoomDashboard: View {
    @Bindable var session: Session
    let showSetup: () -> Void
    @State private var orbit = RoomOrbit()
    @State private var inspected: String?
    @Environment(\.openSettings) private var openSettings

    private var lights: [RoomLight] {
        guard let area = session.area else { return [] }
        return area.layout.paths.enumerated().map { index, path in
            let name = path.first?.serviceID.flatMap { session.lightNames[$0] }
            // Hue can split one light across several disconnected paths.
            return RoomLight(path, id: "path-\(index)", name: name ?? "Light \(index + 1)")
        }
    }

    private func distinctLights(_ paths: [RoomLight]) -> [RoomLight] {
        var seen = Set<String>()
        return paths.filter { light in
            guard let service = light.service else { return false }
            return seen.insert(service).inserted
        }
    }

    private var service: String? {
        if let controls = session.manual {
            guard let selected = controls.selected else { return nil }
            return controls.snapshot.serviceLights.first { $0.value == selected }?.key
        }
        return session.running ? inspected : nil
    }

    private func selectLight(_ light: RoomLight) {
        guard let service = light.service else { return }
        if session.running { inspected = service }
        else { session.openControls(service: service) }
    }

    var body: some View {
        let roomLights = lights
        HStack(spacing: 0) {
            Group {
                if session.manual != nil || service != nil {
                    inspector
                } else {
                    sidebar(distinctLights(roomLights))
                }
            }
            .frame(width: session.manual == nil && service == nil ? 214 : 344)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(.bar)
            Divider()
            VStack(spacing: 15) {
                header
                if session.failed { ErrorNotice(session: session).frame(height: 44) }
                if let area = session.area {
                    LiveRoom(session: session, area: area, lights: roomLights, orbit: $orbit,
                             service: service, selectLight: selectLight)
                        .id(area.id)
                } else {
                    VStack(spacing: 12) {
                        LightMap(preview: session.preview, channels: session.previewChannels, layout: nil,
                                 names: [:], zeroBrightness: session.brightness == 0)
                            .frame(width: 320, height: 178)
                        if !session.connected {
                            Button("Set Up a Hue Bridge…", action: showSetup).disabled(session.busy)
                        } else {
                            Text("Choose an area or create one to sync your lights.").foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                HStack(spacing: 18) {
                    DisplayPicker(session: session).disabled(session.busy)
                    PresetPicker(session: session).frame(width: 175)
                }
                SyncAdjustments(session: session)
                SyncActions(session: session).frame(height: 30)
            }.padding(20)
        }
        .onChange(of: session.running) { _, running in if !running { inspected = nil } }
        .onChange(of: session.selected) { _, _ in inspected = nil; orbit = RoomOrbit() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text(session.area?.name ?? "Sample layout").font(.title2.bold()).lineLimit(1)
            if session.running {
                Circle().fill(.green).frame(width: 7, height: 7)
                Text(session.activity == .preview ? "Preview" : session.activity == .test ? "Testing" : "Syncing")
                    .foregroundStyle(.secondary)
            } else if session.busy {
                ProgressView().controlSize(.small)
            } else if session.connected && !session.failed {
                Circle().fill(.green).frame(width: 7, height: 7)
                Text("Connected").foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if session.area != nil {
                Button("Reset View", systemImage: "arrow.counterclockwise") { orbit = RoomOrbit() }
                    .labelStyle(.iconOnly).help("Reset View")
                Button("Edit Layout", systemImage: "pencil") { session.beginLayout(new: false) }
                    .disabled(session.busy)
            }
            Button("Settings…", systemImage: "gearshape") { openSettings() }
                .labelStyle(.iconOnly).help("Settings")
        }.frame(height: 28)
    }

    private func sidebar(_ lights: [RoomLight]) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    section("Areas")
                    ForEach(session.areas) { area in
                        row(area.name, icon: "lightbulb.2", active: session.selected == area.id) {
                            session.selected = area.id
                        }.disabled(session.busy && session.selected != area.id)
                    }
                    if session.connected {
                        row("New Area…", icon: "plus") { session.beginLayout(new: true) }
                            .disabled(session.busy)
                    }
                    if !lights.isEmpty {
                        section("Lights").padding(.top, 14)
                        if !session.running {
                            row("All lights", icon: "lightbulb.2.fill") { session.openControls(service: nil) }
                                .disabled(session.busy)
                        }
                        ForEach(lights.indices, id: \.self) { index in
                            let light = lights[index]
                            row(light.name, icon: light.positions.count > 1 ? "light.strip.2" : "lightbulb") {
                                selectLight(light)
                            }.disabled(session.busy && !session.running)
                        }
                    }
                }.padding(12)
            }
            Divider()
            VStack(spacing: 3) {
                if session.area != nil {
                    row("Test Lights", icon: "lightbulb.max") {
                        session.perform { try await session.testLights() }
                    }
                }
                if !session.address.isEmpty {
                    row("Reconnect Bridge", icon: "arrow.clockwise") { session.reconnect() }
                }
                row("Set Up Afterglow…", icon: "wrench.and.screwdriver", action: showSetup)
            }.padding(12).disabled(session.busy)
        }
    }

    private func section(_ title: String) -> some View {
        Text(title).font(.callout.weight(.semibold)).foregroundStyle(.secondary)
            .padding(.horizontal, 8).padding(.vertical, 5)
    }

    private func row(_ title: String, icon: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon).frame(width: 17).foregroundStyle(Color.accentColor)
                Text(title).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).frame(height: 30)
            .background(Color.accentColor.opacity(active ? 0.18 : 0), in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).help(title)
    }

    private var inspector: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let manual = session.manual {
                ManualPanel(session: session, controls: manual).frame(height: 390)
                if session.showingCachedLights {
                    Text("Couldn’t refresh. Showing last known values.").font(.caption).foregroundStyle(.orange)
                }
            } else {
                Button("Back", systemImage: "chevron.left") { inspected = nil }
                Text(lights.first { $0.service == service }?.name ?? "Light").font(.headline)
                Text("Stop sync or preview to change the light’s power and color.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if let service {
                Divider()
                CalibrationControls(session: session, service: service)
            }
            Spacer(minLength: 0)
        }.padding(16)
    }
}

private struct LiveRoom: View {
    let session: Session
    let area: Area
    let lights: [RoomLight]
    @Binding var orbit: RoomOrbit
    let service: String?
    let selectLight: (RoomLight) -> Void

    private var spots: [String: [RoomPreview.Spot]] {
        let colors = session.preview.colors
        var spots = [String: [RoomPreview.Spot]]()
        for (index, path) in area.layout.paths.enumerated() {
            let id = lights[index].id
            if colors.count == area.channels.count {
                spots[id] = path.map { .init(position: $0.position, color: colors[$0.colorIndex]) }
            } else if let manual = session.manual, let service = lights[index].service,
                      let lampID = manual.snapshot.serviceLights[service],
                      let lamp = manual.lamps.first(where: { $0.id == lampID }) {
                let brightness = lamp.power ? Float(lamp.brightness ?? 100) / 100 : 0
                let color = (lamp.color ?? RGB(1, 1, 1)).scaled(by: brightness)
                spots[id] = path.map { .init(position: $0.position, color: color) }
            }
        }
        return spots
    }

    var body: some View {
        PlacementRoom(lights: lights, selected: .constant(lights.firstIndex { service != nil && $0.service == service } ?? -1),
                      anchor: .constant(0), orbit: $orbit, spots: spots, select: { selectLight(lights[$0]) })
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(alignment: .bottom) {
                Text(session.running ? "Click a light to calibrate · Drag to rotate" : "Click a light to adjust · Drag to rotate")
                    .font(.caption).foregroundStyle(.secondary).padding(.bottom, 8).allowsHitTesting(false)
            }
    }
}

private struct CalibrationControls: View {
    @Bindable var session: Session
    let service: String

    var body: some View {
        let channels = session.previewChannels.filter { $0.services.contains(service) }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Sync calibration").font(.headline)
                Spacer()
                Button("Reset") { session.calibration[service] = nil }.controlSize(.small)
                    .disabled(session.calibration[service] == nil)
            }
            let value = Binding(get: { session.calibration[service] ?? Calibration() },
                                set: { session.calibration[service] = $0 })
            HStack {
                Text("Dimmer")
                Slider(value: value.brightness, in: 0...1).accessibilityLabel("Relative brightness")
                Text(value.wrappedValue.brightness.formatted(.percent.precision(.fractionLength(0))))
                    .monospacedDigit().frame(width: 42, alignment: .trailing)
            }
            HStack {
                Text("Cooler")
                Slider(value: value.warmth, in: -1...1).accessibilityLabel("Color balance")
                Text("Warmer")
            }
            HStack(spacing: 12) {
                SamplingMap(channels: channels, preferEdges: session.capturePrefersEdges ?? session.preferEdges)
                    .frame(width: 96, height: 54).clipShape(RoundedRectangle(cornerRadius: 5))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Screen sampling regions").fontWeight(.medium)
                    Text(channels.contains { $0.services.count > 1 }
                         ? "Shared channels average the lights’ calibration."
                         : "Applies to preview and sync on this Mac.")
                        .foregroundStyle(.secondary)
                }
            }.font(.caption)
        }
    }
}

private struct SamplingMap: View, Equatable {
    let channels: [Channel]
    let preferEdges: Bool

    var body: some View {
        let w = ColorSampler.columns, h = ColorSampler.rows
        let sampler = ColorSampler(width: w, height: h, channels: channels, preferEdges: preferEdges)
        if let data = CGDataProvider(data: Data(sampler.samplingMap) as CFData),
           let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w,
                               space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [], provider: data,
                               decode: nil, shouldInterpolate: true, intent: .defaultIntent) {
            Image(decorative: image, scale: 1).resizable().colorMultiply(.accentColor)
        }
    }
}
