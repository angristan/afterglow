import AfterglowCore
import SwiftUI

struct AreaEditor: View {
    let session: Session
    let close: () -> Void
    @State private var draft: AreaDraft?
    @State private var error: String?

    var body: some View {
        Group {
            if let draft {
                AreaForm(session: session, draft: draft, close: close) { changes, name in
                    session.perform {
                        do {
                            try await session.saveArea(changes, copyName: name)
                            close()
                        } catch {
                            self.error = error.localizedDescription
                        }
                    }
                }
                .disabled(session.busy)
            } else {
                VStack(spacing: 16) {
                    if let error {
                        Text(error).multilineTextAlignment(.center).frame(maxWidth: 350)
                    } else {
                        ProgressView("Reading light positions…")
                    }
                    Button("Close", action: close).keyboardShortcut(.cancelAction)
                }
                .task {
                    do { draft = try await session.areaDraft() }
                    catch { self.error = error.localizedDescription }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .alert("Couldn’t save area", isPresented: Binding(
            get: { draft != nil && error != nil }, set: { if !$0 { error = nil } }
        )) { Button("OK") {} } message: { Text(error ?? "") }
    }
}

struct AreaForm: View {
    @Bindable var session: Session
    @State var draft: AreaDraft
    let close: () -> Void
    let save: (AreaDraft, String?) -> Void
    @State private var selected = 0
    @State private var anchor = 0
    @State private var orbit = RoomOrbit()
    @State private var copyChoice: Bool?
    private var copy: Bool { draft.isNew || (copyChoice ?? (draft.membershipChanged || !copyName.isEmpty)) }
    @State private var copyName = ""
    @State private var confirming = false
    @State private var undo: [AreaDraft] = []
    @State private var redo: [AreaDraft] = []
    @State private var dragging = false
    @State private var recorded = false
    @State private var spots = [String: [RoomPreview.Spot]]()
    @State private var identifying = false
    @State private var problem: String?
    @AppStorage("snapToWalls") private var snap = true

    private var edits: Binding<AreaDraft> {
        Binding(get: { draft }, set: { next in
            guard next.lights != draft.lights else { return }
            if !dragging || !recorded {
                if undo.count >= 100 { undo.removeFirst() }
                undo.append(draft)
                recorded = true
            }
            redo.removeAll()
            draft = next
        })
    }

    private func editing(_ active: Bool) {
        dragging = active
        recorded = false
    }

    private var light: AreaDraft.Light { draft.lights[selected] }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                sidebar.frame(width: 224)
                Divider()
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        Text(light.name).font(.headline).lineLimit(1).help(light.name)
                        Spacer()
                        Button("Identify", systemImage: "lightbulb.max") {
                            let service = light.id
                            identifying = true
                            Task {
                                defer { identifying = false }
                                do { try await session.identify(service) }
                                catch { problem = error.localizedDescription }
                            }
                        }.disabled(identifying).help("Flash this physical light once.")
                        Toggle("Preview", systemImage: "eye", isOn: $session.roomPreview)
                            .toggleStyle(.button).help("Preview screen colors without changing your lights.")
                        Button("Reset View", systemImage: "arrow.counterclockwise") { orbit = RoomOrbit() }
                            .help("Return the camera to its starting angle.")
                    }
                    .controlSize(.small)
                    .labelStyle(EditorActionLabel())
                    PlacementRoom(lights: draft.lights.map(RoomLight.init), selected: $selected,
                                  anchor: $anchor, orbit: $orbit, spots: spots, snap: snap, editing: editing,
                                  move: { edits.wrappedValue.place($0, at: $1) })
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(alignment: .bottom) {
                            Text("Drag empty space to rotate · Drag ↕ to adjust height")
                                .font(.caption).foregroundStyle(.secondary).padding(.bottom, 8)
                                .allowsHitTesting(false)
                        }
                    HStack {
                        Button("Undo", systemImage: "arrow.uturn.backward") {
                            guard let previous = undo.popLast() else { return }
                            redo.append(draft)
                            anchor = 0
                            draft = previous
                        }.disabled(undo.isEmpty).keyboardShortcut("z")
                        Button("Redo", systemImage: "arrow.uturn.forward") {
                            guard let next = redo.popLast() else { return }
                            undo.append(draft)
                            anchor = 0
                            draft = next
                        }.disabled(redo.isEmpty).keyboardShortcut("z", modifiers: [.command, .shift])
                        Spacer()
                        if session.roomPreview && draft.changed {
                            Text("Estimated colors").foregroundStyle(.secondary)
                                .help("Hue assigns shared channels when you save.")
                        }
                        Toggle("Snap to walls", isOn: $snap).toggleStyle(.checkbox)
                    }.controlSize(.small)
                    inspector
                }.padding(20)
            }
            Divider()
            footer.disabled(identifying)
        }
        .task(id: session.roomPreview) {
            if session.roomPreview { await preview() } else { spots = [:] }
        }
        .onDisappear { session.roomPreview = false }
        .alert("Area editor", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") {}
        } message: { Text(problem ?? "") }
        .alert("Change the lights in “\(draft.name)”?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) {}
            Button("Update Area") { save(draft, nil) }
        } message: {
            Text("This changes which lights sync in every app that uses this area. To keep the original, cancel and choose Save as New Area.")
        }
    }

    private func preview() async {
        do {
            let capture = try await Capture(displayID: session.display, channels: nil, detectBars: session.detectBars)
            try Task.checkCancellation()
            try await capture.start()
            defer { Task { await capture.stop() } }
            var last = draft.lights
            let preferEdges = session.preferEdges
            let detectBars = session.detectBars
            var layout = RoomPreview(draft, preferEdges: preferEdges, calibration: session.calibration)
            var blended = [RGB](repeating: .black, count: layout.corrections.count)
            while !Task.isCancelled {
                if last != draft.lights {
                    layout = RoomPreview(draft, preferEdges: preferEdges, calibration: session.calibration)
                    last = draft.lights
                    if blended.count != layout.corrections.count {
                        blended = [RGB](repeating: .black, count: layout.corrections.count)
                    }
                }
                if let colors = try capture.editorColors(using: layout.sampler, detectBars: detectBars) {
                    await capture.adapt(to: colors)
                    try Task.checkCancellation()
                    session.blend(colors, corrections: layout.corrections, interval: capture.interval, into: &blended)
                    let next = layout.spots(colors: blended.map { $0.scaled(by: session.brightness) })
                    if next != spots { spots = next }
                }
                try await Task.sleep(for: .milliseconds(capture.interval))
            }
        } catch {
            guard !Task.isCancelled else { return }
            session.roomPreview = false
            problem = error.localizedDescription
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(draft.name).font(.title2.bold()).lineLimit(1).help(draft.name)
                .padding(.horizontal, 16).padding(.top, 18)
            Text(draft.count == 1 ? "1 light selected" : "\(draft.count) lights selected")
                .foregroundStyle(.secondary).padding(.horizontal, 16)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    rows(original: true)
                    if draft.lights.contains(where: { $0.original.isEmpty }) {
                        Text(draft.isNew ? "Available lights" : "Other lights").font(.callout.weight(.medium)).foregroundStyle(.secondary)
                            .padding(.leading, 8).padding(.top, 14).padding(.bottom, 4)
                        rows(original: false)
                    }
                }.padding(8)
            }
        }.background(.bar)
    }

    private func rows(original: Bool) -> some View {
        ForEach(draft.lights.indices.filter { !draft.lights[$0].original.isEmpty == original }, id: \.self) { i in
            let item = draft.lights[i]
            HStack(spacing: 8) {
                Toggle(item.name, isOn: Binding(get: { item.included }, set: { enabled in
                    edits.wrappedValue.include(i, enabled)
                    if enabled || selected == i {
                        selected = enabled ? i : draft.lights.firstIndex(where: \.included) ?? i
                        anchor = 0
                    }
                })).toggleStyle(.checkbox).labelsHidden()
                Button {
                    selected = i
                    anchor = 0
                } label: {
                    Text(item.name).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).help(item.name)
            }
            .padding(.vertical, 6).padding(.horizontal, 8)
            .background(Color.accentColor.opacity(i == selected ? 0.18 : 0), in: RoundedRectangle(cornerRadius: 6))
        }
    }

    private var inspector: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if !light.included {
                    Text("Check this light to include it in sync.")
                } else if light.positions.count > 1 {
                    Picker("Position", selection: $anchor) {
                        ForEach(light.positions.indices, id: \.self) { i in
                            Text(light.positions.count == 2 ? (i == 0 ? "1 Start" : "2 End") : "\(i + 1)").tag(i)
                        }
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 128)
                    Button("Reverse", systemImage: "arrow.left.arrow.right") {
                        edits.wrappedValue.place(selected, at: light.positions.reversed())
                    }.help("Reverse the order of the strip’s segments.")
                } else {
                    Text(light.segmented ? "Hue sets the strip’s shape. Drag its anchor to move it." : "Drag the light to move it.")
                }
                Spacer(minLength: 0)
                if light.canChooseShape && light.included {
                    Toggle("Two ends", isOn: Binding(get: { light.positions.count > 1 }, set: { two in
                        let a = light.positions[0]
                        var b = a
                        b.x += a.x > 0 ? -0.5 : 0.5
                        anchor = 0
                        edits.wrappedValue.place(selected, at: two ? [a, b] : [a])
                    })).toggleStyle(.checkbox)
                }
            }
            .font(.callout).foregroundStyle(.secondary).frame(height: 24)
            Grid(horizontalSpacing: 12, verticalSpacing: 6) {
                axis("Left", "Right", \.x)
                axis("Back", "Front", \.y)
                axis("Floor", "Ceiling", \.z)
            }.disabled(!light.included)
        }
    }

    private func axis(_ low: String, _ high: String, _ key: WritableKeyPath<Channel.Position, Float>) -> some View {
        GridRow {
            Text(low).gridColumnAlignment(.trailing)
            Slider(value: Binding(get: {
                light.positions[anchor][keyPath: key]
            }, set: { value in
                var points = light.positions
                points[anchor][keyPath: key] = value
                edits.wrappedValue.place(selected, at: points)
            }), in: -1...1, onEditingChanged: editing).accessibilityLabel("\(low) to \(high)")
            Text(high).gridColumnAlignment(.leading)
        }.font(.callout)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if draft.isNew {
                Text("Area name")
            } else {
                Toggle("Save as New Area", isOn: Binding(get: { copy }, set: { copyChoice = $0 })).toggleStyle(.checkbox)
            }
            if copy {
                TextField("New area name", text: $copyName).textFieldStyle(.roundedBorder)
            } else {
                Text("Updates “\(draft.name)” on the Hue Bridge").lineLimit(1).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button("Cancel", action: close).keyboardShortcut(.cancelAction)
            Button(copy ? "Create Area" : "Save") {
                if !copy && draft.membershipChanged { confirming = true }
                else { save(draft, copy ? copyName : nil) }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(draft.count == 0 || (copy ? copyName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty : !draft.changed))
        }
        .padding(.horizontal, 20).frame(height: 62)
    }
}

private struct EditorActionLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.frame(width: 16, height: 16)
            configuration.title.lineLimit(1)
        }
        .frame(width: 86, height: 18)
    }
}
