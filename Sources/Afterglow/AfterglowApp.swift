import AppKit
import SwiftUI

@main
struct AfterglowApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra("Afterglow", systemImage: "sun.horizon.fill") {
            Panel(session: delegate.session)
        }.menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let session = Session()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(sleeping),
            name: NSWorkspace.willSleepNotification, object: nil)
    }

    @objc private func sleeping() { session.stop() }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard session.busy else { return .terminateNow }
        Task {
            await session.shutdown()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

struct Panel: View {
    @Bindable var session: Session
    @State private var displays = NSScreen.screens

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Afterglow", systemImage: "sun.horizon.fill").font(.headline)
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut("q")
            }
            VStack(alignment: .leading, spacing: 10) {
                Picker("Display", selection: $session.display) {
                    ForEach(displays, id: \.self) { screen in
                        if let number = screen.deviceDescription[.init("NSScreenNumber")] as? NSNumber {
                            Text(screen.localizedName).tag(number.uint32Value)
                        }
                    }
                }
                Divider()
                HStack {
                    TextField("Bridge IPv4 address", text: $session.address)
                        .textFieldStyle(.roundedBorder)
                    if session.discovered.count > 1 {
                        Menu("Bridges") {
                            ForEach(session.discovered, id: \.self) { address in
                                Button(address) { session.address = address }
                            }
                        }.fixedSize()
                    }
                    Button("Find") { session.perform { try await session.discover() } }
                }
                if let identity = session.identity {
                    Text("Bridge ID: \(identity.id)").monospaced()
                    Text("SHA-256: \(identity.fingerprint)").font(.caption2.monospaced())
                        .foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    Button("Pair") { session.perform { try await session.pair() } }
                } else {
                    HStack {
                        Button("Connect") { session.perform { try await session.connect() } }
                        Button("Pair again…") { session.perform { try await session.connect(repair: true) } }
                    }.disabled(session.address.isEmpty)
                }
                if !session.areas.isEmpty {
                    Picker("Area", selection: $session.selected) {
                        ForEach(session.areas) { area in Text(area.name).tag(Optional(area.id)) }
                    }
                }
            }.disabled(session.busy)
            Divider()
            LabeledContent("Brightness") { Slider(value: $session.brightness, in: 0...1) }
            LabeledContent("Response") { Slider(value: $session.responsiveness, in: 0.05...1) }
            SwatchStrip(preview: session.preview)
            Text(session.status).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if session.running {
                Button("Stop") { session.stop() }.keyboardShortcut(.cancelAction)
            } else {
                HStack {
                    Button("Preview") { session.perform { try await session.start(preview: true) } }
                    Button("Test lights") { session.perform { try await session.testLights() } }
                        .disabled(session.areas.isEmpty)
                        .help("Cycle red, green and blue for three seconds at up to 25% brightness.")
                    Spacer()
                    Button("Start sync") { session.perform { try await session.start(preview: false) } }
                        .disabled(session.areas.isEmpty).buttonStyle(.borderedProminent)
                }.disabled(session.busy)
            }
        }
        .padding(16).frame(width: 336)
        .background(PanelAnchor(preview: session.preview))
        .onAppear { displays = NSScreen.screens }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            displays = NSScreen.screens
        }
    }
}
