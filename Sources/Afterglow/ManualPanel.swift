import AfterglowCore
import SwiftUI

struct ManualPanel: View {
    let session: Session
    @Bindable var controls: ManualControls

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Button("Back", systemImage: "chevron.left", action: session.closeControls)
                    .keyboardShortcut(.cancelAction).fixedSize()
                Spacer()
                Picker("Control", selection: $controls.selected) {
                    Text("All lights (\(controls.lamps.count))").tag(UUID?.none)
                    Divider()
                    ForEach(controls.lamps) { lamp in
                        Text(lamp.name).tag(Optional(lamp.id))
                    }
                }
                .labelsHidden().accessibilityLabel("Lights to control")
            }
            Divider()
            LightEditor(session: session,
                        lamps: controls.lamps.filter { controls.selected == nil || $0.id == controls.selected })
                .id(controls.selected)
        }
    }
}

private struct LightEditor: View {
    let session: Session
    let lamps: [ManualLights.Lamp]

    private var currentPower: Bool? {
        let values = Set(lamps.map(\.power))
        return values.count == 1 ? values.first : nil
    }

    private var level: Double {
        let levels = lamps.compactMap(\.brightness)
        return levels.reduce(0, +) / Double(max(1, levels.count))
    }

    private var currentColor: RGB? {
        guard let first = lamps.first?.color, lamps.allSatisfy({ $0.color == first }) else { return nil }
        return first
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Label("Power", systemImage: "power")
                Spacer()
                Picker("Power", selection: Binding(get: { currentPower }, set: { value in
                    if let value { session.editLight(.power(value)) }
                })) {
                    if currentPower == nil { Text("Mixed").tag(Bool?.none) }
                    Text("Off").tag(Optional(false))
                    Text("On").tag(Optional(true))
                }.pickerStyle(.segmented).labelsHidden().frame(width: 170, alignment: .trailing)
            }

            HStack {
                Label("Brightness", systemImage: "sun.max")
                Slider(value: Binding(get: { max(1, level) }, set: { session.editLight(.brightness($0)) }), in: 1...100)
                    .accessibilityLabel("Light brightness")
                Text(Set(lamps.compactMap(\.brightness)).count > 1
                     ? "Mixed" : "\(Int(level.rounded()))%")
                    .font(.caption.monospacedDigit()).frame(width: 38, alignment: .trailing)
            }.disabled(lamps.contains { $0.brightness == nil })

            VStack(spacing: 8) {
                HStack {
                    Label("Color", systemImage: "paintpalette")
                    Spacer()
                    if let rgb = currentColor {
                        Circle().fill(rgb.swatch).frame(width: 16, height: 16)
                            .overlay(Circle().stroke(.secondary.opacity(0.5)))
                    } else {
                        Text("Mixed").font(.caption).foregroundStyle(.secondary)
                    }
                }
                LightPalette { session.editLight(.color($0)) }
            }.disabled(lamps.contains { $0.color == nil })
            Text("Changes take effect immediately. Adjusting brightness or color turns the selected lights on.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}

private extension RGB {
    var swatch: Color { Color(red: Double(r), green: Double(g), blue: Double(b)) }
}

private struct LightPalette: View {
    let choose: (RGB) -> Void
    @State private var position: CGPoint?
    private static let presets: [(String, RGB)] = [
        ("Warm white", RGB(1, 0.73, 0.44)), ("White", RGB(1, 1, 1)),
        ("Red", RGB(1, 0, 0)), ("Orange", RGB(1, 0.4, 0)), ("Yellow", RGB(1, 0.9, 0)),
        ("Green", RGB(0, 1, 0.25)), ("Cyan", RGB(0, 0.85, 1)), ("Blue", RGB(0, 0.2, 1)),
        ("Violet", RGB(0.55, 0.1, 1)), ("Pink", RGB(1, 0.1, 0.5))
    ]

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            LinearGradient(colors: (0...6).map { Color(hue: Double($0) / 6, saturation: 1, brightness: 1) },
                           startPoint: .leading, endPoint: .trailing)
                .overlay(LinearGradient(colors: [.white.opacity(0), .white], startPoint: .top, endPoint: .bottom))
                .clipShape(RoundedRectangle(cornerRadius: 9))
                .overlay {
                    if let position {
                        Circle().stroke(.white, lineWidth: 2).shadow(radius: 2)
                            .frame(width: 13, height: 13).position(position)
                    }
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                    let x = min(size.width, max(0, event.location.x))
                    let y = min(size.height, max(0, event.location.y))
                    position = CGPoint(x: x, y: y)
                    guard let color = NSColor(hue: x / size.width, saturation: 1 - y / size.height,
                                              brightness: 1, alpha: 1).usingColorSpace(.sRGB) else { return }
                    choose(RGB(Float(color.redComponent), Float(color.greenComponent), Float(color.blueComponent)))
                })
        }.frame(height: 130)
        HStack {
            ForEach(Self.presets, id: \.0) { name, rgb in
                Button {
                    position = nil
                    choose(rgb)
                } label: {
                    Circle().fill(rgb.swatch).frame(width: 23, height: 23)
                        .overlay(Circle().stroke(.secondary.opacity(0.35)))
                }
                .buttonStyle(.plain).help(name).accessibilityLabel(name)
                .frame(maxWidth: .infinity)
            }
        }
    }
}
