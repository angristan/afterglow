import AfterglowCore
import SwiftUI

@MainActor @Observable
final class SwatchPreview {
    @ObservationIgnored weak var anchor: NSView?
    private(set) var colors: [RGB] = []

    func update(_ blended: [RGB], brightness: Float) {
        guard let window = anchor?.window, window.isVisible, window.occlusionState.contains(.visible) else { return }
        let next = blended.map { RGB($0.r * brightness, $0.g * brightness, $0.b * brightness) }
        if colors != next { colors = next }
    }

    func clear() {
        if !colors.isEmpty { colors = [] }
    }
}

// MenuBarExtra can keep the SwiftUI hierarchy alive while its window is hidden.
struct PanelAnchor: NSViewRepresentable {
    let preview: SwatchPreview

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        preview.anchor = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

struct SwatchStrip: View {
    let preview: SwatchPreview

    var body: some View {
        let colors = preview.colors
        if !colors.isEmpty {
            HStack(spacing: 2) {
                ForEach(Array(colors.enumerated()), id: \.offset) { _, c in
                    Color(red: Double(c.r), green: Double(c.g), blue: Double(c.b))
                }
            }.frame(height: 32).clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }
}
